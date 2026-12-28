// The ray marching shader's body, shared by every solid and fold family: a wrapper in
// shaders/ sets shader_type and render_mode, defines one SOLID_* and one FOLD_*, and
// includes this file. With MAPPED too, the material chooses its mapping, and with DRIFT its
// pattern changes with the camera's distance, the place and the time. The shader of a
// prefab of several solids, which RayMarchPrefabBaker writes, defines PREFAB and brings
// their distance itself.
//
// The solid's own mesh is drawn as usual. Each fragment marches on from where its ray
// enters the mesh, through the solid's distance field with a fractal carved into it, and
// hands Godot the albedo, normal and depth it finds, so Forward+ lights and shadows the
// result like a mesh. The fractal only carves, and only a shell `shell_depth` deep, so:
//   - nothing sticks out of the mesh, which is all the hull the march needs;
//   - the surface is never nearer than the fragment (what render_mode depth_behind asks);
//     a prefab's mesh may lie a little outside its solids, by hull_margin at most;
//   - below the shell the solid is whole, and rays get through at the silhouettes only.
//
// SOLID_MESH is a mesh of any shape, whose distance was baked into a texture. That is only
// roughly the mesh, so where the two differ the mesh is right: its own face is drawn where
// the carving left it, and wherever the field has nothing because the mesh is too thin.
//
// With FREE nothing is carved: a fractal set stands free in the mesh, which is only its hull
// and leaves no solid behind (sdf_free.gdshaderinc).
//
// All of it is in the mesh's local space. A uniform scale on the node is fine; a
// non-uniform one makes the pixel's footprint, and so the detail, wrong along some axes.

#ifndef PREFAB
#include "res://Experiments/RayMarch/sdf_solids.gdshaderinc"
#include "res://Experiments/RayMarch/sdf_mappings.gdshaderinc"
#include "res://Experiments/RayMarch/sdf_folds.gdshaderinc"
#include "res://Experiments/RayMarch/raymarch_look.gdshaderinc"
#ifdef DRIFT
#include "res://Experiments/RayMarch/sdf_drift.gdshaderinc"
#endif

uniform float shell_depth = 0.5;
// Carve the fractal out of the shell, instead of keeping it and carving the rest.
uniform bool carve_fractal = false;
uniform float iterations : hint_range(0.0, 12.0) = 6.0;

uniform vec3 color_surface : source_color = vec3(0.7);
uniform vec3 color_deep : source_color = vec3(0.2);
uniform vec3 color_trap_a : source_color = vec3(0.6, 0.4, 0.3);
uniform vec3 color_trap_b : source_color = vec3(0.3, 0.4, 0.5);
uniform float trap_strength : hint_range(0.0, 1.0) = 0.7;
// 0: the colours above, by the traps. 1: a cosine palette along the orbit's closest distance
// to the centre. 2: the same palette in flat bands, by the iteration that came closest.
uniform int color_mode = 0;
// palette_mid + palette_swing * cos(2 pi (palette_rate * x + palette_phase)), for each of
// red, green and blue. Linear, not sRGB.
uniform vec3 palette_mid = vec3(0.5);
uniform vec3 palette_swing = vec3(0.5);
uniform vec3 palette_rate = vec3(1.0);
uniform vec3 palette_phase = vec3(0.0, 0.33, 0.67);
// Light from the creases and the bottom of the shell; 0 for none.
uniform vec3 crease_color : source_color = vec3(1.0, 0.35, 0.08);
uniform float crease_energy = 0.0;
uniform float metallic : hint_range(0.0, 1.0) = 0.0;
uniform float roughness : hint_range(0.0, 1.0) = 0.9;

#ifdef SOLID_MESH
// The mesh's own texture and colour, for its face, and the same baked through the solid, for
// what is carved out of it: there the texture where the ray came in would slide over the
// carving as the camera moves.
uniform sampler2D surface_texture : source_color, filter_linear_mipmap, repeat_enable, hint_default_white;
uniform vec3 surface_tint : source_color = vec3(1.0);
uniform sampler3D field_color : source_color, filter_linear, repeat_disable;
// How the other colours come from it, as RayMarchPreset has them: a turn of the hue, and
// factors for the saturation and the value. A colour of its own instead, by its alpha.
uniform vec3 trap_a_hsv = vec3(0.05, 1.3, 0.85);
uniform vec3 trap_b_hsv = vec3(-0.08, 1.4, 1.1);
uniform vec3 deep_hsv = vec3(0.02, 1.8, 0.5);
uniform float tint = 0.12;
uniform vec4 base_color : source_color = vec4(0.0);

vec3 shifted(vec3 hsv, vec3 by) {
	hsv = vec3(hsv.x + by.x, clamp(vec2(hsv.y + tint, hsv.z) * by.yz, vec2(0.0), vec2(1.0)));
	vec3 c = hsv.z * mix(vec3(1.0), clamp(abs(fract(hsv.x + vec3(1.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0) - 1.0, vec3(0.0), vec3(1.0)), hsv.y);
	return pow(c, vec3(2.2));
}

vec3 to_hsv(vec3 linear) {
	vec3 c = pow(linear, vec3(1.0 / 2.2));
	float most = max(c.r, max(c.g, c.b));
	float range = most - min(c.r, min(c.g, c.b));
	float hue = 0.0;
	if (range > 1e-5) {
		if (most == c.r) {
			hue = (c.g - c.b) / range;
		} else if (most == c.g) {
			hue = 2.0 + (c.b - c.r) / range;
		} else {
			hue = 4.0 + (c.r - c.g) / range;
		}
	}
	return vec3(fract(hue / 6.0), range / max(most, 1e-5), most);
}

// The look's colours at a place where the mesh has the colour `own`.
void color_by(inout Look look, vec3 own) {
	look.color_surface = mix(own, base_color.rgb, base_color.a);
	vec3 hsv = to_hsv(look.color_surface);
	look.color_trap_a = shifted(hsv, trap_a_hsv);
	look.color_trap_b = shifted(hsv, trap_b_hsv);
	look.color_deep = shifted(hsv, deep_hsv);
}
#endif

#ifdef SOLID_MESH
// Whether the mesh is too thin for the field here: there is no inside behind its face. `n`
// is the face's normal. A ray that only cuts off an edge of a thick part finds none on its
// way either, but there straight in is different.
bool too_thin(vec3 p, vec3 n) {
	for (int i = 1; i <= 4; i++) {
		if (solid_distance(p - n * field_texel * 0.5 * float(i)) < 0.0) {
			return false;
		}
	}
	return true;
}
#endif

// What the march below asks of the solid; a prefab's shader has its own of each.
#ifdef FREE
const float hull_margin = 5e-4;
#include "res://Experiments/RayMarch/sdf_free.gdshaderinc"
#else
#ifdef DRIFT
#define LEVELS Drifted
#else
#define LEVELS float
#endif
// How far outside the solid the mesh, and so a ray's start, can be.
#ifdef SOLID_MESH
uniform float hull_margin = 0.02;
#else
const float hull_margin = 5e-4;
#endif

float least_cell() {
	return min(cell.x, min(cell.y, cell.z));
}

// `eps`, what counts as a hit, is for a prefab's only.
float carved_distance(vec3 p, LEVELS levels, float eps, out float ds, out vec4 trap) {
	ds = solid_distance(p);
	// An uneven cell stretches space, by its shortest side at most.
#ifdef DRIFT
	float df = drifted_distance(p, levels, ds, trap) * least_cell() * mapping_bound;
#else
	vec3 q = into_cell(to_cells(p, ds));
	float df = fold_distance(q, levels, trap) * least_cell() * mapping_bound;
#endif
	if (carve_fractal) {
		df = -df;
	}
	return max(ds, min(df, ds + shell_depth));
}

float carved(vec3 p, LEVELS levels) {
	float ds;
	vec4 trap;
	return carved_distance(p, levels, 0.0, ds, trap);
}

// The levels to march where details smaller than `footprint` (local units) are dropped.
float levels_for(float footprint) {
	return levels_shown(footprint, 2.0 * least_cell(), fold_scale, iterations);
}

float levels_at_most(float most) {
	return min(iterations, most);
}

float whole_shell() {
	return shell_depth;
}

// The look at the hit, whose `ds` and `trap` the march's last step gave.
Look look_at(vec3 p, LEVELS levels, inout float ds, inout vec4 trap) {
#ifdef DRIFT
	vec3 phase = palette_phase + drift_phase * levels.drift;
	float wave = 0.5 + 0.5 * cos(TAU * drift_glow_rate * levels.drift);
	// Narrow waves, higher than an even light of the same energy.
	float energy = crease_energy * mix(1.0, 1.6 * wave * wave, drift_glow);
	vec3 of_palette = max(palette_mid + palette_swing * cos(TAU * (palette_rate * sqrt(min(trap.w, 4.0)) + phase)), vec3(0.0));
	return Look(color_surface, color_deep, color_trap_a, color_trap_b, trap_strength, color_mode,
			palette_mid, palette_swing, palette_rate, phase, mix(crease_color, of_palette, glow_palette), energy,
			metallic, roughness, shell_depth, least_cell(), levels.levels);
#else
	return Look(color_surface, color_deep, color_trap_a, color_trap_b, trap_strength, color_mode,
			palette_mid, palette_swing, palette_rate, palette_phase, crease_color, crease_energy,
			metallic, roughness, shell_depth, least_cell(), levels);
#endif
}
#endif
#endif

#ifdef VERTEX_FOLD
// The cheap comparison, for a finely cut SOLID_MESH: no march through each pixel. Each
// vertex goes straight in to where the carving leaves something, and the triangles between
// them stretch.
varying vec3 v_pos;
varying float v_deep;

void vertex() {
	now_rotation = fold_rotation;
	now_offset = fold_offset;
	// The field's slope and not NORMAL, which differs between the triangles that meet at an
	// edge, and would tear them apart.
	vec2 k = vec2(1.0, -1.0);
	vec3 n = k.xyy * solid_distance(VERTEX + k.xyy * field_texel) + k.yyx * solid_distance(VERTEX + k.yyx * field_texel)
			+ k.yxy * solid_distance(VERTEX + k.yxy * field_texel) + k.xxx * solid_distance(VERTEX + k.xxx * field_texel);
	n = dot(n, n) > 0.0 ? normalize(n) : NORMAL;
	v_deep = 0.0;
	for (int i = 0; i < 24; i++) {
		float d = carved(VERTEX - n * v_deep, iterations);
		if (d < 1e-3 * shell_depth || v_deep >= shell_depth) {
			break;
		}
		v_deep = min(v_deep + d * 0.9, shell_depth);
	}
	VERTEX -= n * v_deep;
	v_pos = VERTEX;
}

void fragment() {
	vec3 n = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
	NORMAL = dot(n, VIEW) < 0.0 ? -n : n;
	Look look = Look(vec3(0.0), vec3(0.0), vec3(0.0), vec3(0.0), 0.0, 0, vec3(0.0), vec3(0.0), vec3(0.0), vec3(0.0),
			vec3(0.0), 0.0, metallic, roughness, shell_depth, 0.0, 0.0);
	color_by(look, texture(surface_texture, UV).rgb * surface_tint);
	ALBEDO = mix(look.color_surface, look.color_deep, 0.7 * smoothstep(0.1, 1.0, v_deep / shell_depth));
	METALLIC = metallic;
	ROUGHNESS = roughness;
}
#else
uniform int max_steps = 96;
// The part of the distance to step: 1 where it is a true bound, less for an estimate.
uniform float relaxation : hint_range(0.1, 1.0) = 1.0;
// A level is dropped once its details are smaller than this many pixels.
uniform float detail_pixels = 2.0;
// How much sooner detail goes on a surface seen at a grazing angle, where a pixel covers
// more of it: 0 not at all, 1 by the pixel's whole length along the surface.
uniform float detail_grazing : hint_range(0.0, 1.0) = 0.5;
// How close counts as a hit, in pixels.
uniform float hit_pixels = 0.5;
// The part of the picture's size the view is drawn at, where a temporal upscaler makes the
// rest: pixels above then mean the finished picture's, as VIEWPORT_SIZE is the drawn size.
// Set at run time, by Tools/view_scaling.gd.
uniform float view_scale = 1.0;

// 0: march in the shadow pass as in the picture. 1: with shadow_iterations and
// shadow_steps. 2: do not march, cast the plain mesh's shadow from shell_depth inside.
uniform int shadow_mode = 1;
uniform float shadow_iterations = 3.0;
uniform int shadow_steps = 32;
// Pushes the caster away from the light, in metres.
uniform float shadow_push = 0.02;

uniform float ao_strength : hint_range(0.0, 1.0) = 1.0;
// How much the occlusion also darkens direct light: a stand-in for shadows too fine for
// the shadow map.
uniform float ao_direct : hint_range(0.0, 1.0) = 0.4;

// 1: the number of steps as a heat map, blue (0) to red (max_steps).
uniform int debug_view = 0;

varying vec3 v_pos;
varying vec3 v_ray;

vec3 palette(Look look, float x) {
	return max(look.palette_mid + look.palette_swing * cos(TAU * (look.palette_rate * x + look.palette_phase)), vec3(0.0));
}

vec3 heat(float x) {
	return clamp(vec3(3.0 * x - 1.0, 2.0 - abs(4.0 * x - 2.0), 1.5 - 3.0 * x), vec3(0.0), vec3(1.0));
}

void vertex() {
	v_pos = VERTEX;
#ifdef PREFAB
	PREFAB_VERTEX
#else
	now_rotation = fold_rotation;
	if (spin_speed != 0.0) {
		now_rotation = turn(spin_axis, TIME * spin_speed) * fold_rotation;
	}
	now_offset = fold_offset + breathe_amount * sin(TIME * breathe_speed);
#endif
#ifdef FREE
	float swing;
	now_drift = vec2(drift_of(MODEL_MATRIX[3].xyz, MAIN_CAM_INV_VIEW_MATRIX[3].xyz, TIME, swing), TIME * run_speed);
	now_rotation = turn(drift_axis, drift_rotation * swing) * now_rotation;
	now_offset += drift_offset * sin(swing);
#ifdef WARP
	now_warp = warp_phase + TIME * warp_speed * vec3(1.0, -1.3, 0.8);
#ifdef FLOW
	now_middle = carried(now_warp);
#endif
#endif
#endif
#ifdef DRIFT
	// Not v_ray's eye: in the shadow pass that is the light's.
	v_camera = (inverse(MODEL_MATRIX) * vec4(MAIN_CAM_INV_VIEW_MATRIX[3].xyz, 1.0)).xyz;
	v_seed_scale = vec2(drift_own_seed >= 0.0 ? drift_own_seed : hash3(floor(MODEL_MATRIX[3].xyz * 8.0 + 0.5) + 500.0).x, length(MODEL_MATRIX[0].xyz));
#endif
	mat4 inv_mv = inverse(MODELVIEW_MATRIX);
	if (PROJECTION_MATRIX[2][3] == 0.0) {
		v_ray = (inv_mv * vec4(0.0, 0.0, -1.0, 0.0)).xyz;
	} else {
		v_ray = VERTEX - (inv_mv * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	}
}

void fragment() {
	vec3 rd = normalize(v_ray);
#ifdef DRIFT
	float levels_shown_here;
#define SHOWN levels_shown_here
#else
	LEVELS levels;
#define SHOWN levels
#endif
	float eps;
	int steps = max_steps;
	// A pixel's width at distance 1, and the distance the ray has come already.
	float pixel = 0.0;
	float along = 0.0;
	if (IN_SHADOW_PASS) {
		SHOWN = levels_at_most(shadow_mode == 0 ? 12.0 : shadow_iterations);
		steps = shadow_mode == 0 ? max_steps : shadow_steps;
		eps = 0.004 * least_cell();
	} else {
		pixel = view_scale * 2.0 / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);
		along = length(v_ray);
		// The hull's slope stands for the surface's: it is known before the march.
		float facing = max(abs(dot(normalize(NORMAL), VIEW)), 0.02);
		SHOWN = levels_for(pixel * along / pow(facing, detail_grazing) * detail_pixels);
		eps = max(pixel * along * hit_pixels, 1e-4);
	}

#ifdef DRIFT
	LEVELS levels = drift_at(v_pos, levels_shown_here, TIME);
#endif

	float t = 0.0;
	float ds = 0.0;
	vec4 trap = vec4(1.0, 1.0, 0.0, 1.0);
	int used = 0;
	bool on_hull = false;
#ifdef SOLID_MESH
	bool plain = false;
#endif
	// Thrown away after the loop only: a discard in it makes all of it slower.
	bool missed = false;
	if (IN_SHADOW_PASS && shadow_mode == 2) {
		t = whole_shell();
	} else {
		for (int i = 0; i < steps; i++) {
			vec3 p = v_pos + rd * t;
			float d = carved_distance(p, levels, eps, ds, trap);
			used = i + 1;
			if (d < eps) {
				// The mesh's facets lie a little inside the true solid, so a ray can start
				// inside the carved surface: that is the solid's own face.
#ifdef SOLID_MESH
				// Here the face can also be a little way on, as the field has it.
				on_hull = d <= ds && t < 2.0 * hull_margin;
				t = on_hull ? 0.0 : t;
#elif !defined(PREFAB)
				on_hull = i == 0;
#endif
				break;
			}
			// Out of the solid: it is convex, or (a torus, a prefab) the ray's next way in
			// is another front face, with a fragment of its own.
			if (ds > max(eps, hull_margin)) {
#ifdef SOLID_MESH
				if (too_thin(v_pos, normalize((vec4(NORMAL, 0.0) * (VIEW_MATRIX * MODEL_MATRIX)).xyz))) {
					plain = true;
					on_hull = true;
					t = 0.0;
					break;
				}
#endif
				missed = true;
				break;
			}
#ifdef DRIFT
			t += min(d * relaxation, drifted_exit(p, rd, levels));
#else
			t += min(d * relaxation, cell_exit(p, rd));
#endif
			if (!IN_SHADOW_PASS) {
				eps = max(pixel * (along + t) * hit_pixels, 1e-4);
			}
		}
	}
	if (missed) {
		discard;
	}
	vec3 hit = v_pos + rd * t;
	if (IN_SHADOW_PASS) {
#ifdef WITH_PATH
		t += path_push_at(hit, shadow_push);
#else
		t += shadow_push;
#endif
	}

	vec3 surf_view = (VIEW_MATRIX * (MODEL_MATRIX * vec4(v_pos + rd * t, 1.0))).xyz;
	vec4 clip = PROJECTION_MATRIX * vec4(surf_view, 1.0);
	// Reverse Z: nearer is larger. Never nearer than the mesh, as depth_behind promises.
	DEPTH = min(clip.z / clip.w, FRAGCOORD.z);

	if (!IN_SHADOW_PASS) {
		Look look = look_at(hit, levels, ds, trap);
#ifdef SOLID_MESH
		if (on_hull) {
			ds = 0.0;
		}
		vec3 own = texture(surface_texture, UV).rgb * surface_tint;
		vec3 baked = textureLod(field_color, (hit - field_from) / field_size, 0.0).rgb;
		color_by(look, on_hull ? own : mix(own, baked, smoothstep(0.0, field_texel, t)));
#endif
		vec3 n;
		if (on_hull) {
			n = normalize(NORMAL);
			// To local space, for the occlusion.
			n = normalize((vec4(n, 0.0) * (VIEW_MATRIX * MODEL_MATRIX)).xyz);
#ifdef SOLID_MESH
		} else if (solid_distance(hit) + shell_depth <= carved(hit, levels) + 1e-5) {
			// The bottom of the shell is the field's own shape, whose slope jumps from texel
			// to texel: take it over a whole one.
			vec2 k = vec2(1.0, -1.0);
			float e = field_texel;
			n = normalize(k.xyy * solid_distance(hit + k.xyy * e) + k.yyx * solid_distance(hit + k.yyx * e)
					+ k.yxy * solid_distance(hit + k.yxy * e) + k.xxx * solid_distance(hit + k.xxx * e) + 1e-12);
#endif
		} else {
			vec2 k = vec2(1.0, -1.0);
			float e = max(eps, 2e-4);
			n = normalize(k.xyy * carved(hit + k.xyy * e, levels) + k.yyx * carved(hit + k.yyx * e, levels)
					+ k.yxy * carved(hit + k.yxy * e, levels) + k.xxx * carved(hit + k.xxx * e, levels) + 1e-12);
		}
		// Occlusion from the field: how much closer the surface is than an open one would
		// be, at four heights over it. SSAO does not see these solids, which are not in the
		// depth prepass.
		float occ = 0.0;
		float w = 1.0;
		float reach = 0.6 * min(look.shell_depth, look.least_cell);
		for (int i = 1; i <= 4; i++) {
			float h = reach * float(i * i) / 16.0 + eps;
			occ += w * max(h - carved(hit + n * h, levels), 0.0) / h;
			w *= 0.75;
		}
		occ = clamp(occ / 2.73, 0.0, 1.0);
#ifdef SOLID_MESH
		if (plain) {
			occ = 0.0;
		}
#endif
		float ao = 1.0 - ao_strength * occ;

		float deep = clamp(-ds / look.shell_depth, 0.0, 1.0);
		// The traps mean nothing where no level is left: fade them to the plain colour.
		float shown = look.trap_strength * clamp(look.levels, 0.0, 1.0);
		vec3 col = mix(look.color_surface, look.color_trap_a, shown * smoothstep(0.0, 1.0, 1.0 - min(trap.w, 1.0)));
		col = mix(col, look.color_trap_b, shown * smoothstep(0.75, 1.0, 1.0 - trap.y));
		if (look.color_mode != 0) {
			float along_palette = look.color_mode == 1 ? sqrt(min(trap.w, 4.0)) : trap.z / 6.0;
			col = mix(look.color_surface, palette(look, along_palette), shown);
		}
		// The core is flat: the traps keep some pattern on it.
		col = mix(col, look.color_deep, 0.7 * smoothstep(0.1, 1.0, deep));

		ALBEDO = col;
		NORMAL = normalize((VIEW_MATRIX * MODEL_MATRIX * vec4(n, 0.0)).xyz);
		METALLIC = look.metallic;
		ROUGHNESS = look.roughness;
		if (look.crease_energy > 0.0) {
			// Faded with the levels, or a far solid would glow where its detail is gone.
			float glow = smoothstep(0.25, 0.9, occ) * smoothstep(0.05, 0.6, deep) + 0.2 * smoothstep(0.7, 1.0, deep);
#if defined(FOLD_PATH) || defined(WITH_PATH)
			// A path has no creases: its light runs along it.
			glow = 1.0;
#endif
			EMISSION = look.crease_color * look.crease_energy * glow * clamp(look.levels, 0.0, 1.0);
		}
		AO = ao;
		AO_LIGHT_AFFECT = ao_direct;
		LIGHT_VERTEX = surf_view;
		if (debug_view == 1) {
			ALBEDO = vec3(0.0);
			SPECULAR = 0.0;
			EMISSION = heat(float(used) / float(max_steps));
		}
	}
}
#endif
