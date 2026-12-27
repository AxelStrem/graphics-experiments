// The shader of a tree that stands free in a box, for a wrapper that defines TREE_BROAD or
// TREE_FIR (sdf_tree.gdshaderinc). It marches as raymarch_body.gdshaderinc does, from where a
// pixel's ray enters the box, and differs in what a tree needs:
//   - a coarse field of distances, baked of the same formulas by tools/bake_trees.gd, takes the
//     ray through open space, which is most of its way; the folds are asked close to something;
//   - a step ends where the ray leaves the part of space that its distance is right for;
//   - how much detail there is, is one number for the whole tree, from the distance of the
//     camera to its box, so that its shadow has the same leaves;
//   - bark and leaves have materials of their own, and light goes through a leaf;
//   - with INSIDE it draws the box's back faces, for a camera in the box, which sees no front
//     of it. Such a pass draws nothing for a camera outside, and casts no shadow.
#include "res://Experiments/RayMarch/sdf_tree.gdshaderinc"

// Half the box's size.
uniform vec3 hull_half = vec3(1.0);
// Local units for each of the tree's metres, and how much of it has grown.
uniform float tree_scale = 1.0;
uniform float grown : hint_range(0.0, 1.0) = 1.0;
uniform int tree_seed = 1;
// Tells trees of one preset apart, from 0 to 1.
uniform float drift_own_seed = 0.0;

// The distances in the tree's box, one tree above the other: how many, how large a texel is in
// metres, and how large all of one tree's part is. 0 trees: there is no field, and the folds do it alone.
uniform sampler3D field : filter_linear, repeat_disable;
uniform float field_trees = 0.0;
uniform float field_texel = 0.09;
uniform vec3 field_size = vec3(9.0);
// Added to what the march keeps away from things by it: with much, the field only shades.
uniform float field_margin = 0.0;

// The wind: how far it bends the top, in metres, how far the waves in it push the crown about,
// and how fast it goes. The name holds "speed" for Tools/capture, which stops what moves by that.
uniform float wind_bend = 0.12;
uniform float wind_wave = 0.03;
uniform float wind_speed = 1.0;
uniform vec2 wind_toward = vec2(0.8, 0.6);

uniform vec3 bark_color : source_color = vec3(0.3, 0.23, 0.17);
uniform vec3 bark_dark : source_color = vec3(0.1, 0.075, 0.055);
uniform float bark_depth : hint_range(0.0, 0.3) = 0.12;
// What is on the floor of the cracks, and how much of leaf_glow shines in them.
uniform vec3 bark_floor : source_color = vec3(0.05, 0.045, 0.03);
uniform float bark_glow = 0.0;
uniform vec3 leaf_color : source_color = vec3(0.2, 0.36, 0.08);
uniform vec3 leaf_color_b : source_color = vec3(0.4, 0.45, 0.1);
// What is left of the light that goes through a leaf.
uniform vec3 leaf_through : source_color = vec3(0.45, 0.6, 0.1);
uniform float leaf_through_energy = 0.6;
uniform float leaf_roughness : hint_range(0.0, 1.0) = 0.45;
uniform vec3 leaf_glow : source_color = vec3(0.2, 0.9, 1.0);
uniform float leaf_glow_energy = 0.0;
// The crown's middle and half size, for the light deep in it.
uniform vec3 crown_middle = vec3(0.0, 5.5, 0.0);
uniform vec3 crown_half = vec3(3.0, 3.0, 3.0);
uniform float crown_dark : hint_range(0.0, 1.0) = 0.6;

uniform int max_steps = 48;
uniform float relaxation : hint_range(0.1, 1.0) = 0.9;
uniform float hit_pixels = 0.5;
// How much more counts as a hit with each step after the first quarter of
// max_steps.
uniform float creep = 0.04;
uniform float view_scale = 1.0;
// A leaf is at least this many pixels long: with the distance there are fewer and larger ones.
uniform float leaf_pixels = 5.0;
// How much larger the leaves get for each level of twigs that goes.
uniform float leaf_growth = 1.7;
// The levels to keep, however far.
uniform float levels_least = 3.0;

uniform int shadow_mode = 1;
uniform int shadow_steps = 32;
uniform float shadow_push = 0.04;
// A pixel's width at a distance of 1, for the shadow, which does not know the camera's lens.
uniform float shadow_pixel = 0.0011;

uniform float ao_strength : hint_range(0.0, 1.0) = 1.0;
uniform float ao_direct : hint_range(0.0, 1.0) = 0.25;
uniform int debug_view = 0;

varying vec3 v_pos;
varying vec3 v_ray;
// How far the camera is from the box, in local units.
varying flat float now_away;
// Which of the field's trees this is.
varying flat uint now_tree;

// A local point in the tree's metres, the wind's bend taken out.
vec3 to_tree(vec3 p) {
	p.y += hull_half.y;
	p /= tree_scale * max(grown, 1e-3);
	float high = clamp(p.y / tree_height, 0.0, 1.2);
	p.xz -= now_wind.xy * high * high;
	// Branches next to each other move together.
	p += wind_wave * high * sin(p.yzx * vec3(1.7, 1.3, 1.5) + now_wind.z * vec3(1.9, 2.3, 1.6));
	return p;
}

// What the field stores is from -0.1 to 0.6 metres.
float field_at(vec3 p) {
	vec3 at = clamp(vec3(p.xz / field_size.xz + 0.5, p.y / field_size.y).xzy, vec3(0.0), vec3(1.0));
	// Not into the next tree's.
	float edge = 0.5 * field_texel / field_size.y;
	at.y = (clamp(at.y, edge, 1.0 - edge) + float(now_tree)) / field_trees;
	return textureLod(field, at, 0.0).r * 0.7 - 0.1;
}

float carved(vec3 p, Tree tree, out vec4 trap, out vec4 bark, out vec3 crack) {
	float s = tree_scale * max(grown, 1e-3);
	float d = tree_distance(to_tree(p), tree, trap, bark, crack) * s;
	trap.z *= s;
	return d;
}

// What of the tree is drawn where a pixel is `footprint` metres wide.
Tree shown_at(float footprint, vec3 rd) {
	// 0 where the preset's leaves are large enough, and 1 for each level less.
	float less = max(log(leaf_pixels * footprint / max(leaf_size, 1e-3)) / log(leaf_growth), 0.0);
#ifdef TREE_BROAD
	less = min(less, max(levels_most - levels_least, 0.0));
	float levels = levels_most - less;
	return Tree(rd, levels, pow(leaf_growth, less), 0.0, FAR);
#else
	float coat = clamp(2.5 * footprint / needle_size - 0.3, 0.0, 1.0);
	return Tree(rd, 1.0, 1.0, coat, FAR);
#endif
}

float noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	uvec3 u = uvec3(ivec3(i) + 32768);
	uint n = u.x + u.y * 1619u + u.z * 31337u;
	vec4 a = vec4(hash4(n).x, hash4(n + 1u).x, hash4(n + 1619u).x, hash4(n + 1620u).x);
	n += 31337u;
	vec4 b = vec4(hash4(n).x, hash4(n + 1u).x, hash4(n + 1619u).x, hash4(n + 1620u).x);
	a = mix(a, b, f.z);
	a.xy = mix(a.xy, a.zw, f.y);
	return mix(a.x, a.y, f.x);
}

void vertex() {
	v_pos = VERTEX;
	mat4 to_local = inverse(MODEL_MATRIX);
	vec3 eye = (to_local * vec4(MAIN_CAM_INV_VIEW_MATRIX[3].xyz, 1.0)).xyz;
	vec3 beyond = abs(eye) - hull_half;
	now_away = length(max(beyond, vec3(0.0)));
	now_tree = field_trees > 0.0 ? uint(clamp(drift_own_seed, 0.0, 0.9999) * field_trees) : uint(drift_own_seed * 64.0);
	now_seed = seed_of(tree_seed, now_tree);

	// Gusts come over the land with the wind, so trees bend one after the other.
	vec3 place = MODEL_MATRIX[3].xyz;
	float t = TIME * wind_speed;
	float at = t - dot(place.xz, wind_toward) * 0.25;
	float gust = 0.5 + 0.3 * sin(at * 0.7) + 0.2 * sin(at * 1.63 + 1.0);
	float sway = gust + 0.25 * sin(at * 2.1 + 0.5);
	vec2 bend = wind_bend * (wind_toward * sway + vec2(-wind_toward.y, wind_toward.x) * 0.3 * sin(at * 1.3 + 2.0));
	// The wind's direction is the world's.
	bend = (to_local * vec4(bend.x, 0.0, bend.y, 0.0)).xz * length(MODEL_MATRIX[0].xyz);
	now_wind = vec4(bend, t + dot(place.xz, vec2(0.37, 0.73)), gust);

	leaf_slant = vec2(tan(leaf_tilt), cos(leaf_tilt));
#ifdef TREE_FIR
	whorl_wedge = wedge(whorl_count);
#endif

	mat4 inv_mv = inverse(MODELVIEW_MATRIX);
	if (PROJECTION_MATRIX[2][3] == 0.0) {
		v_ray = (inv_mv * vec4(0.0, 0.0, -1.0, 0.0)).xyz;
	} else {
		v_ray = VERTEX - (inv_mv * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	}
#ifdef INSIDE
	// Near the box too: its front would be cut open by the camera's near plane.
	if (now_away * length(MODEL_MATRIX[0].xyz) > 0.3) {
		POSITION = vec4(2.0, 2.0, 2.0, 1.0);
	} else {
		POSITION = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	}
#endif
}

void fragment() {
	vec3 rd = normalize(v_ray);
	vec3 from = v_pos;
	// A pixel's width at distance 1, and the distance the ray has come already.
	float pixel = 0.0;
	float along = 0.0;
	float s = tree_scale * max(grown, 1e-3);
	int steps = max_steps;
	Tree tree;
	if (IN_SHADOW_PASS) {
		tree = shown_at(shadow_pixel * now_away / s, rd);
		steps = shadow_mode == 0 ? max_steps : shadow_steps;
	} else {
		pixel = view_scale * 2.0 / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);
		along = length(v_ray);
		tree = shown_at(pixel * now_away / s, rd);
	}
	// The least distance that counts as a hit, however small a pixel is there.
	float least = detail_levels > 0.0 && !IN_SHADOW_PASS ? 2e-5 : 2e-4;
	// Where the ray leaves the box.
	vec3 safe = mix(rd, vec3(1e-6), lessThan(abs(rd), vec3(1e-6)));
#ifdef INSIDE
	// From the camera, or where it comes into the box.
	from = v_pos - rd * along;
	// The camera's near plane (Z is reversed), in local units.
	float near_plane = PROJECTION_MATRIX[3][2] / (1.0 + PROJECTION_MATRIX[2][2]) / length(MODEL_MATRIX[0].xyz);
	vec3 to_front = (-sign(safe) * hull_half - from) / safe;
	float start = max(max(to_front.x, max(to_front.y, to_front.z)), detail_levels > 0.0 ? min(near_plane, 0.05) : 0.05);
	from += rd * start;
	along = start;
	// Rays that creep along the needles and leaves up close: with too few steps, the background shows
	// between them, or they come out too thick.
	if (detail_levels > 0.0) {
		steps *= 2;
	}
#endif
	vec3 to_back = (sign(safe) * hull_half - from) / safe;
	float last = min(to_back.x, min(to_back.y, to_back.z));
	float eps = IN_SHADOW_PASS ? 0.003 * s : max(pixel * along * hit_pixels, least * s);
	// The wind's bend stretches space by this much at most.
	float shorter = relaxation / (1.0 + 2.4 * length(now_wind.xy) / tree_height + 2.0 * wind_wave);

	float t = 0.0;
	vec4 trap = vec4(0.0);
	vec4 bark = vec4(0.0);
	vec3 crack = vec3(0.0);
	int used = 0;
	float d = 0.0;
	if (grown <= 0.0) {
		discard;
	}
	// What the field cannot know: its own coarseness, the thin branches' swing, and the larger
	// leaves far away.
	float unsure = field_margin + 0.9 * field_texel + 1.5 * wind_swing + 1.2 * leaf_size * tree.leaf * clamp((tree.leaf - 1.0) * 3.0, 0.0, 1.0);
	// Thrown away after the loop only: a discard in it makes all of it slower.
	bool missed = false;
	for (int i = 0; i < steps; i++) {
		if (field_trees > 0.0) {
			for (int k = 0; k < 48 && t <= last; k++) {
				float open = field_at(to_tree(from + rd * t)) - unsure;
				if (open < 0.02) {
					break;
				}
				t += open * shorter * s;
			}
			if (t > last) {
				missed = true;
				break;
			}
			eps = IN_SHADOW_PASS ? eps : max(pixel * (along + t) * hit_pixels, least * s);
		}
		if (!IN_SHADOW_PASS) {
			tree.fine = pixel * (along + t) / s;
		}
		d = carved(from + rd * t, tree, trap, bark, crack);
		// How far it goes on into the next part of space: not past the finest needles there.
		float over = 3e-3 * s;
		if (detail_levels > 0.0 && !IN_SHADOW_PASS) {
			over = clamp(0.01 * (along + t), 0.1 * over, over);
		}
		used = i + 1;
		// A ray that creeps along the leaves counts as a hit sooner and sooner: the few that need
		// very many steps would cost more than all the others, which wait for them.
		if (d < eps * (1.0 + creep * max(float(i) - 0.25 * float(steps), 0.0))) {
			break;
		}
		t += min(d * shorter, trap.z + max(eps, over));
		if (t > last) {
			missed = true;
			break;
		}
		if (!IN_SHADOW_PASS) {
			eps = max(pixel * (along + t) * hit_pixels, least * s);
		}
	}
	if (missed) {
		discard;
	}
	// Out of steps, with nothing here.
	if (d > 3.0 * eps * (1.0 + creep * 0.75 * float(steps))) {
		discard;
	}
	vec3 hit = from + rd * t;
	bool leaf = trap.x > 0.5;
	float own = trap.y;
	float where = trap.w;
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

	if (!IN_SHADOW_PASS) {
		float footprint = pixel * (along + t);
		vec4 unused;
		vec4 nowhere;
		vec3 no_crack;
		vec2 k = vec2(1.0, -1.0);
		float e = max(eps, detail_levels > 0.0 ? least * s : 5e-4 * s);
		vec3 n = normalize(k.xyy * carved(hit + k.xyy * e, tree, unused, nowhere, no_crack) + k.yyx * carved(hit + k.yyx * e, tree, unused, nowhere, no_crack)
				+ k.yxy * carved(hit + k.yxy * e, tree, unused, nowhere, no_crack) + k.xxx * carved(hit + k.xxx * e, tree, unused, nowhere, no_crack) + 1e-12);
		vec3 at = to_tree(hit);
		vec3 of_crown = (at - crown_middle) / crown_half;
		vec3 outward = normalize(of_crown / crown_half + 1e-6);
		// Occlusion: how much closer something is than it would be over an open surface.
		float occ = 0.0;
		if (field_trees > 0.0) {
			vec3 q = at + n * 0.1;
			occ = max(0.1 - max(field_at(q), 0.0), 0.0) / 0.1 + 0.8 * max(0.25 - field_at(q + n * 0.15), 0.0) / 0.25
					+ 0.6 * max(0.5 - field_at(q + n * 0.4), 0.0) / 0.5;
			occ = clamp(occ / 2.4, 0.0, 1.0);
		}
		float deep = 1.0 - smoothstep(0.25, 1.0, length(of_crown));
		float ao = (1.0 - ao_strength * 0.8 * occ) * (1.0 - crown_dark * deep);

		vec3 col;
		if (leaf) {
			float fine = clamp(leaf_size * tree.leaf * s / footprint / 12.0, 0.0, 1.0);
			col = mix(leaf_color, leaf_color_b, mix(0.4, own * own, 0.35 + 0.65 * fine));
#ifdef TREE_BROAD
			// A lighter line down the middle.
			col *= 1.0 + 0.35 * fine * (1.0 - smoothstep(0.03, 0.14, where));
#else
			col = mix(col * 0.55, col, where);
#endif
			n = normalize(mix(n, outward, mix(0.55, 0.2, fine)));
			ROUGHNESS = clamp(leaf_roughness + 0.25 * (own - 0.5) + 0.3 * (1.0 - fine), 0.05, 1.0);
			SPECULAR = 0.4;
			BACKLIGHT = leaf_through * leaf_through_energy * (0.7 + 0.6 * own) * (1.0 - 0.3 * deep);
			EMISSION = leaf_glow * leaf_glow_energy * (0.3 + own * own);
		} else {
			// Ridges along the wood, which thin twigs do not have.
			float thick = clamp(where, 0.02, 0.5);
			vec3 q = bark.xyz * vec3(17.0, 2.6, 17.0);
			float shown = clamp(0.03 / footprint * s, 0.0, 1.0) * smoothstep(0.015, 0.08, thick) * bark.w;
			// The real cracks take the place of these as the camera comes near.
			shown *= 1.0 - crack.z;
			float ridge = abs(noise(q) - 0.5) * 2.0 + 0.5 * (noise(q * vec3(2.7, 4.0, 2.7)) - 0.5);
			col = mix(bark_dark, bark_color, mix(0.7, 0.35 + 0.65 * smoothstep(0.0, 0.5, ridge), shown));
			vec3 slope = vec3(noise(q + vec3(0.2, 0.0, 0.0)) - noise(q - vec3(0.2, 0.0, 0.0)), 0.0,
					noise(q + vec3(0.0, 0.0, 0.2)) - noise(q - vec3(0.0, 0.0, 0.2)));
			n = normalize(n - slope * sign(noise(q) - 0.5) * bark_depth * 8.0 * shown);
			col = mix(col * (1.0 + 0.7 * (crack.y - 0.5) * crack.z), bark_floor, 0.9 * crack.x);
			ao *= 1.0 - 0.5 * crack.x;
			EMISSION = leaf_glow * bark_glow * crack.x * crack.x * crack.x;
			ROUGHNESS = 0.95;
			SPECULAR = 0.3;
		}
		ALBEDO = col;
		NORMAL = normalize((VIEW_MATRIX * MODEL_MATRIX * vec4(n, 0.0)).xyz);
		AO = ao;
		AO_LIGHT_AFFECT = ao_direct;
		LIGHT_VERTEX = surf_view;
		if (debug_view == 1) {
			ALBEDO = vec3(0.0);
			SPECULAR = 0.0;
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
}
