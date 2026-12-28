// A fractal set that stands free, for a wrapper that defines FREE: the mesh, a box or a
// sphere, is only the hull it is looked for in, and none of the solid is left. The set is one
// cell as large as the hull. Included by raymarch_body.gdshaderinc, in place of its carving.
//
// What is made of the set, in this order:
//   - WITH_PATH a baked path runs through it: its tube melts into the set, or lies in a channel
//     that is cut for it;
//   - a core, a rounded box, may melt into it;
//   - with a SKIN_* the folds of a wall are carved into its surface, as into a solid's.
//
// With WARP space is bent before the set is asked, unevenly, so that what the set repeats is
// nowhere quite the same. Neither the hull nor the core nor the skin is. With FLOW too it is
// bent another way, by the flow of an attractor.
//
// The drift is one number for the whole object here, not for each ray, so that the object
// keeps one shape from all sides and in its shadow. It comes from the distance of the object's
// centre to the camera, its seed, and the time.

// How large the set is, from 0, nothing, to 1.
uniform float grown : hint_range(0.0, 1.0) = 1.0;

// The core's half size without its rounding, and how wide the melting is, in local units; 0
// for no core.
uniform vec3 core_center = vec3(0.0);
uniform vec3 core_half = vec3(0.0);
uniform float core_round = 0.3;
uniform float core_blend = 0.0;

uniform float drift_distance = 0.0;
uniform float drift_near = 2.0;
uniform float drift_seed = 0.0;
uniform float drift_own_seed = -1.0;
uniform float drift_speed = 0.0;
uniform float drift_limit = 0.0;
uniform float drift_rotation = 0.0;
uniform vec3 drift_axis = vec3(0.0, 1.0, 0.0);
uniform vec3 drift_offset = vec3(0.0);
uniform float drift_phase = 0.0;

// Light that runs along a path: how many lights a round of the angle has, how much of it
// each takes, and how fast they go, in rounds a second.
uniform float run_count = 1.0;
uniform float run_length : hint_range(0.0, 1.0) = 0.3;
uniform float run_speed = 0.0;
// How far the palette and the lights move on from the first line of a path to its last.
uniform float line_phase = 0.0;
uniform float glow_palette : hint_range(0.0, 1.0) = 0.0;

// The drift, and how far the lights have run.
varying flat vec2 now_drift;

#ifdef SKIN
uniform float skin_cell = 0.2;
uniform float skin_depth = 0.05;
uniform float skin_iterations : hint_range(0.0, 12.0) = 4.0;
uniform float skin_scale = 3.0;
uniform vec3 skin_offset = vec3(1.0);
uniform mat3 skin_rotation = mat3(1.0);
uniform float skin_min_radius2 = 0.25;
#endif

#ifdef WITH_PATH
// How large the path is beside the set, how wide the two melt, how much wider than the tube its
// channel is, 0 for none, both in units of the path; and how far on in the palette it is.
uniform float path_scale = 0.8;
uniform float path_blend = 0.0;
uniform float path_channel = 0.0;
uniform vec3 path_phase = vec3(0.0);
// The body's shadow_push, where the tube is what casts the shadow.
uniform float path_push = 0.02;
#endif

#ifdef FLOW
// Each point is carried along by the Thomas attractor's rule for speed, without the friction in
// it, for flow_time, before the set is asked. warp_waves and warp_phase are as below.
uniform float flow_time = 0.0;
uniform float warp_waves = 3.0;
uniform vec3 warp_phase = vec3(0.0);
uniform float warp_speed = 0.0;
varying flat vec3 now_warp;
// Where the middle goes, which is taken off again.
varying flat vec3 now_middle;

const int FLOW_STEPS = 4;

vec3 carried(vec3 q) {
	for (int i = 0; i < FLOW_STEPS; i++) {
		q += flow_time / float(FLOW_STEPS) * sin(q.yzx);
	}
	return q;
}

vec3 warped(vec3 p) {
	return (carried(p * warp_waves + now_warp) - now_middle) / warp_waves;
}

// The speed's slope is a matrix with three cosines in it, one in each row and column, so it
// stretches nothing by more than 1: a step of h, with the point itself, by 1 + h at most.
float warp_stretch() {
	return pow(1.0 + abs(flow_time) / float(FLOW_STEPS), float(FLOW_STEPS));
}
#elif defined(WARP)
// Three waves, each across its own way: how far they push, in halves of the hull, how many
// radians they go through in one, and where they begin. The second and the third are 1.7 and
// 2.9 times as short, and push a half and a quarter as far.
uniform float warp_height = 0.0;
uniform float warp_waves = 3.0;
uniform vec3 warp_phase = vec3(0.0);
uniform float warp_speed = 0.0;
varying flat vec3 now_warp;

vec3 warped(vec3 p) {
	vec3 along = warp_waves * vec3(dot(p, vec3(0.36, 0.80, 0.48)), 1.7 * dot(p, vec3(-0.80, 0.36, 0.48)), 2.9 * dot(p, vec3(0.48, -0.48, 0.7344)));
	vec3 push = warp_height * vec3(1.0, 0.5, 0.25) * sin(along + now_warp);
	return p + push.x * vec3(0.8, 0.0, -0.6) + push.y * vec3(0.0, 0.8, -0.6) + push.z * vec3(0.6, 0.8, 0.0);
}

// The most that stretches space: a wave does by its height times its number, and together
// they do by no more than their sum.
float warp_stretch() {
	return 1.0 + warp_height * warp_waves * (1.0 + 0.5 * 1.7 + 0.25 * 2.9);
}
#endif

// The levels of the set, or for a path its tube's least radius; and the levels of the skin, or
// the least radius of the path beside the set.
#define LEVELS vec2

float smooth_min(float a, float b, float k) {
	float h = max(k - abs(a - b), 0.0) / k;
	return min(a, b) - h * h * k * 0.25;
}

// The drift of the object whose centre is at `place` in the world, and in `swing` what of it
// goes to the shape.
float drift_of(vec3 place, vec3 camera, float time, out float swing) {
	float away = max(distance(place, camera) - drift_near, 0.0);
	away *= away / (away + 2.0);
	vec3 h = fract(floor(place * 8.0 + 0.5) * vec3(0.1031, 0.1030, 0.0973));
	h += dot(h, h.yxz + 33.33);
	float seed = drift_own_seed >= 0.0 ? drift_own_seed : fract((h.x + h.y) * h.z);
	float drift = drift_distance * away + drift_seed * seed + drift_speed * time;
	swing = drift_limit > 0.0 ? drift_limit * sin(drift / drift_limit) : drift;
	return drift;
}

float carved_distance(vec3 p, LEVELS levels, float eps, out float ds, out vec4 trap) {
	ds = solid_distance(p);
	float size = cell.x * max(grown, 1e-3);
#ifdef WARP
	float d = fold_distance(warped(p / size), levels.x, trap) * size / warp_stretch();
#elif defined(FOLD_PATH)
	trap = vec4(1.0, 1.0, 0.0, 1.0);
	float d = path_tube(p / size, levels.x / size, 0.0) * size;
#else
	float d = fold_distance(p / size, levels.x, trap) * size;
#endif
#ifdef WITH_PATH
	float path_unit = size * path_scale;
	float tube = path_tube(p / path_unit, levels.y / path_unit, 0.0) * path_unit;
	if (path_channel > 0.0) {
		d = max(d, -path_tube(p / path_unit, levels.y / path_unit, path_channel) * path_unit);
	}
	d = path_blend > 0.0 ? smooth_min(d, tube, path_blend * path_unit) : min(d, tube);
#endif
	if (core_blend > 0.0) {
		vec3 q = abs(p / max(grown, 1e-3) - core_center) - core_half;
		float core = (length(max(q, vec3(0.0))) + min(max(q.x, max(q.y, q.z)), 0.0) - core_round) * grown;
		d = smooth_min(d, core, core_blend * max(grown, 1e-3));
	}
#ifdef SKIN
	// Outside the set the skin changes nothing, and need not be asked.
	float skin_size = skin_cell * grown;
	if (d < 0.05 * skin_size) {
		vec3 q = mirrored_cells(p / skin_size);
		vec4 skin_trap;
#ifdef SKIN_MENGER
		float df = fold_menger(q, levels.y, skin_scale, skin_offset, skin_rotation, skin_trap);
#elif defined(SKIN_KALEIDO)
		float df = fold_kaleido(q, levels.y, skin_scale, skin_offset, skin_rotation, skin_trap);
#else
		float df = fold_boxsphere(q, levels.y, skin_scale, skin_offset, skin_rotation, skin_min_radius2, skin_trap);
#endif
		trap.xy = skin_trap.xy;
		d = max(d, min(df * skin_size, d + skin_depth * grown));
	}
#endif
	if (grown < 1.0) {
		// A set that fills all of space is cut off by the hull, which has to grow with it.
		d = grown > 0.0 ? max(d, solid_distance(p / grown) * grown) : 1.0;
	}
	return max(ds, d);
}

float carved(vec3 p, LEVELS levels) {
	float ds;
	vec4 trap;
	return carved_distance(p, levels, 0.0, ds, trap);
}

LEVELS levels_for(float footprint) {
	LEVELS to = vec2(0.0);
#ifdef FOLD_PATH
	to.x = 0.55 * footprint;
#else
	to.x = levels_shown(footprint, 2.0 * cell.x * max(grown, 1e-3), fold_scale, iterations);
#endif
#ifdef SKIN
	to.y = levels_shown(footprint, 2.0 * skin_cell * max(grown, 1e-3), skin_scale, skin_iterations);
#elif defined(WITH_PATH)
	to.y = 0.55 * footprint;
#endif
	return to;
}

LEVELS levels_at_most(float most) {
#if defined(FOLD_PATH) && defined(SKIN)
	return vec2(0.0, min(skin_iterations, most));
#elif defined(FOLD_PATH)
	return vec2(0.0);
#elif defined(SKIN)
	return min(vec2(iterations, skin_iterations), vec2(most));
#else
	return vec2(min(iterations, most), 0.0);
#endif
}

float least_cell() {
	return cell.x * max(grown, 1e-3);
}

float whole_shell() {
	return 0.0;
}

#ifdef WITH_PATH
// How far a shadow's caster at `p` is pushed off: `of_set` where it is the set.
float path_push_at(vec3 p, float of_set) {
	float unit = cell.x * max(grown, 1e-3) * path_scale;
	// Not only where the tube was hit: a ray that ran out of steps along it stops nearby.
	return path_tube(p / unit, 0.0, 0.0) * unit < 0.5 * path_push ? path_push : of_set;
}
#endif

#if defined(FOLD_PATH) || defined(WITH_PATH)
// How bright the light is at a place on a path: at its head, fading towards its tail.
float running_light(vec2 place) {
	float run = fract(place.x * run_count + line_phase * place.y - now_drift.y);
	return pow(max(1.0 - (1.0 - run) / max(run_length, 1e-3), 0.0), 2.0);
}
#endif

// `ds` says how deep the hit is, for the colours and the light. How far it is below the hull
// means nothing here: what counts as deep is where the orbit came near the set's centre.
Look look_at(vec3 p, LEVELS levels, inout float ds, inout vec4 trap) {
	float reach = 0.5 * cell.x * grown;
	vec3 phase = palette_phase + drift_phase * now_drift.x;
	float energy = crease_energy;
	vec3 light = crease_color;
	float shown = levels.x;
#ifdef FOLD_PATH
	vec2 place = place_on_path(p / (cell.x * grown));
	trap = vec4(trap.xy, 6.0 * place.x, place.x * place.x);
	phase += line_phase * place.y;
	energy *= running_light(place);
	ds = 0.0;
	shown = 1.0;
#ifdef SKIN
	// What is carved out of the tube is deep, and gives the light.
	ds = clamp(path_tube(p / (cell.x * grown), levels.x / (cell.x * grown), 0.0) * cell.x / skin_depth, -1.0, 0.0);
	energy *= smoothstep(0.15, 0.7, -ds);
	ds *= reach;
#endif
#else
	ds = -reach * clamp(1.5 - 1.5 * sqrt(trap.w), 0.0, 1.0);
#endif
#ifdef WITH_PATH
	float unit = cell.x * grown * path_scale;
	vec2 place = place_on_path(p / unit);
	// 1 on the tube, less where it melts into the set, whose own the colours are farther on.
	// From afar a ray stops farther off, so the width counts in pixels too.
	float on_tube = 1.0 - smoothstep(0.0, max(0.5 * path_blend, max(0.1 * path_radius, 2.0 * levels.y / unit)), path_tube(p / unit, levels.y / unit, 0.0));
	trap.w = pow(mix(sqrt(min(trap.w, 4.0)), place.x, on_tube), 2.0);
	phase += on_tube * (path_phase + line_phase * place.y);
	energy *= on_tube * running_light(place);
	ds *= 1.0 - on_tube;
	shown = max(shown, on_tube);
#endif
	if (glow_palette > 0.0) {
		light = mix(light, max(palette_mid + palette_swing * cos(TAU * (palette_rate * sqrt(min(trap.w, 4.0)) + phase)), vec3(0.0)), glow_palette);
	}
	return Look(color_surface, color_deep, color_trap_a, color_trap_b, trap_strength, color_mode,
			palette_mid, palette_swing, palette_rate, phase, light, energy,
			metallic, roughness, reach, reach, shown);
}
