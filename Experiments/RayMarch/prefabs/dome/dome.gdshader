// dome, written by tools/gen_prefabs.gd from its RayMarchPrefab.
shader_type spatial;
render_mode depth_prepass_disabled, depth_behind;

#define PREFAB
#include "res://Experiments/RayMarch/sdf_solids.gdshaderinc"
#include "res://Experiments/RayMarch/sdf_mappings.gdshaderinc"
#include "res://Experiments/RayMarch/sdf_folds.gdshaderinc"
#include "res://Experiments/RayMarch/raymarch_look.gdshaderinc"

// Each group's levels.
#define LEVELS vec4
#define PREFAB_VERTEX ;

uniform float hull_margin = 0.01;
uniform vec4 cut0_size;
uniform vec3 cut0_at;
uniform float cut0_round;
uniform vec4 cut1_size;
uniform vec3 cut1_at;
uniform float cut1_round;
uniform vec4 cut2_size;
uniform vec3 cut2_at;
uniform float cut2_round;
uniform vec4 cut3_size;
uniform vec3 cut3_at;
uniform float cut3_round;
uniform vec4 cut4_size;
uniform vec3 cut4_at;
uniform vec4 g0_s0_size;
uniform vec3 g0_s0_at;
uniform vec4 g0_s1_size;
uniform vec3 g0_s1_at;
uniform float g0_s1_round;
uniform vec4 g0_s2_size;
uniform vec3 g0_s2_at;
uniform vec4 g0_s3_size;
uniform vec3 g0_s3_at;
uniform float g0_shell_depth;
uniform float g0_iterations;
uniform vec3 g0_cell;
uniform vec3 g0_cell_shift;
uniform float g0_fold_scale;
uniform vec3 g0_fold_offset;
uniform mat3 g0_fold_rotation;
uniform vec3 g0_color_surface : source_color;
uniform vec3 g0_color_deep : source_color;
uniform vec3 g0_color_trap_a : source_color;
uniform vec3 g0_color_trap_b : source_color;
uniform float g0_trap_strength;
uniform int g0_color_mode;
uniform vec3 g0_palette_mid;
uniform vec3 g0_palette_swing;
uniform vec3 g0_palette_rate;
uniform vec3 g0_palette_phase;
uniform vec3 g0_crease_color : source_color;
uniform float g0_crease_energy;
uniform float g0_metallic;
uniform float g0_roughness;
uniform int g0_mirror_folds;
uniform vec3 g0_mirror_normal;
uniform float g0_fold_min_radius2;
uniform vec4 g1_s0_size;
uniform vec3 g1_s0_at;
uniform float g1_shell_depth;
uniform float g1_iterations;
uniform vec3 g1_cell;
uniform vec3 g1_cell_shift;
uniform float g1_fold_scale;
uniform vec3 g1_fold_offset;
uniform mat3 g1_fold_rotation;
uniform vec3 g1_color_surface : source_color;
uniform vec3 g1_color_deep : source_color;
uniform vec3 g1_color_trap_a : source_color;
uniform vec3 g1_color_trap_b : source_color;
uniform float g1_trap_strength;
uniform int g1_color_mode;
uniform vec3 g1_palette_mid;
uniform vec3 g1_palette_swing;
uniform vec3 g1_palette_rate;
uniform vec3 g1_palette_phase;
uniform vec3 g1_crease_color : source_color;
uniform float g1_crease_energy;
uniform float g1_metallic;
uniform float g1_roughness;
uniform float g1_fold_min_radius2;
uniform vec4 g2_s0_size;
uniform vec3 g2_s0_at;
uniform vec4 g2_s1_size;
uniform vec3 g2_s1_at;
uniform float g2_s1_round;
uniform float g2_shell_depth;
uniform float g2_iterations;
uniform vec3 g2_cell;
uniform vec3 g2_cell_shift;
uniform float g2_fold_scale;
uniform vec3 g2_fold_offset;
uniform mat3 g2_fold_rotation;
uniform vec3 g2_color_surface : source_color;
uniform vec3 g2_color_deep : source_color;
uniform vec3 g2_color_trap_a : source_color;
uniform vec3 g2_color_trap_b : source_color;
uniform float g2_trap_strength;
uniform int g2_color_mode;
uniform vec3 g2_palette_mid;
uniform vec3 g2_palette_swing;
uniform vec3 g2_palette_rate;
uniform vec3 g2_palette_phase;
uniform vec3 g2_crease_color : source_color;
uniform float g2_crease_energy;
uniform float g2_metallic;
uniform float g2_roughness;

float g0_solid(vec3 p) {
	float d = sd_sphere(p - g0_s0_at, g0_s0_size);
	d = smooth_min(d, sd_cone(p - g0_s1_at, g0_s1_size), g0_s1_round);
	d = max(d, -sd_sphere(p - g0_s2_at, g0_s2_size));
	d = max(d, sd_box(p - g0_s3_at, g0_s3_size));
	return d;
}

float g0_least_cell() {
	return min(g0_cell.x, min(g0_cell.y, g0_cell.z));
}

vec3 g0_in_cell(vec3 p) {
	vec3 q = p - g0_s0_at;
	return mirrored_cells(fold_polyhedral(q, g0_mirror_folds, g0_mirror_normal) / g0_cell + g0_cell_shift);
}

float g0_carved(vec3 p, float ds, float levels, out vec4 trap) {
	float df = fold_boxsphere(g0_in_cell(p), levels, g0_fold_scale, g0_fold_offset, g0_fold_rotation, g0_fold_min_radius2, trap) * g0_least_cell();
	return max(ds, min(df, ds + g0_shell_depth));
}

Look g0_look(float levels) {
	return Look(g0_color_surface, g0_color_deep, g0_color_trap_a, g0_color_trap_b, g0_trap_strength, g0_color_mode, g0_palette_mid, g0_palette_swing, g0_palette_rate, g0_palette_phase, g0_crease_color, g0_crease_energy, g0_metallic, g0_roughness, g0_shell_depth,
			g0_least_cell(), levels);
}

float g1_solid(vec3 p) {
	float d = sd_torus(p - g1_s0_at, g1_s0_size);
	return d;
}

float g1_least_cell() {
	return min(g1_cell.x, min(g1_cell.y, g1_cell.z));
}

vec3 g1_in_cell(vec3 p) {
	vec3 q = p - g1_s0_at;
	return mirrored_cells(q / g1_cell + g1_cell_shift);
}

float g1_carved(vec3 p, float ds, float levels, out vec4 trap) {
	float df = fold_boxsphere(g1_in_cell(p), levels, g1_fold_scale, g1_fold_offset, g1_fold_rotation, g1_fold_min_radius2, trap) * g1_least_cell();
	return max(ds, min(df, ds + g1_shell_depth));
}

Look g1_look(float levels) {
	return Look(g1_color_surface, g1_color_deep, g1_color_trap_a, g1_color_trap_b, g1_trap_strength, g1_color_mode, g1_palette_mid, g1_palette_swing, g1_palette_rate, g1_palette_phase, g1_crease_color, g1_crease_energy, g1_metallic, g1_roughness, g1_shell_depth,
			g1_least_cell(), levels);
}

float g2_solid(vec3 p) {
	float d = sd_sphere(p - g2_s0_at, g2_s0_size);
	d = smooth_min(d, sd_cone(p - g2_s1_at, g2_s1_size), g2_s1_round);
	return d;
}

float g2_least_cell() {
	return min(g2_cell.x, min(g2_cell.y, g2_cell.z));
}

vec3 g2_in_cell(vec3 p) {
	vec3 q = p - g2_s0_at;
	return mirrored_cells(q / g2_cell + g2_cell_shift);
}

float g2_carved(vec3 p, float ds, float levels, out vec4 trap) {
	float df = fold_menger(g2_in_cell(p), levels, g2_fold_scale, g2_fold_offset, g2_fold_rotation, trap) * g2_least_cell();
	return max(ds, min(df, ds + g2_shell_depth));
}

Look g2_look(float levels) {
	return Look(g2_color_surface, g2_color_deep, g2_color_trap_a, g2_color_trap_b, g2_trap_strength, g2_color_mode, g2_palette_mid, g2_palette_swing, g2_palette_rate, g2_palette_phase, g2_crease_color, g2_crease_energy, g2_metallic, g2_roughness, g2_shell_depth,
			g2_least_cell(), levels);
}
// The carved groups put together, and which of them is nearest. Farther than `near` from
// the solids it is their uncarved distance.
float joined(vec3 p, LEVELS levels, float near, out float ds, out int group, out float group_ds, out vec4 trap) {
	group = 0;
	group_ds = 0.0;
	trap = vec4(1.0);
	float c0 = sd_capsule(p - cut0_at, cut0_size);
	float c1 = sd_capsule(p - cut1_at, cut1_size);
	float c2 = sd_capsule(p - cut2_at, cut2_size);
	float c3 = sd_capsule(p - cut3_at, cut3_size);
	float c4 = sd_cone(p - cut4_at, cut4_size);
	float s0 = g0_solid(p);
	s0 = smooth_max(s0, -c0, cut0_round);
	s0 = smooth_max(s0, -c1, cut1_round);
	s0 = smooth_max(s0, -c2, cut2_round);
	s0 = smooth_max(s0, -c3, cut3_round);
	s0 = max(s0, -c4);
	float s1 = g1_solid(p);
	s1 = smooth_max(s1, -c0, cut0_round);
	s1 = smooth_max(s1, -c1, cut1_round);
	s1 = smooth_max(s1, -c2, cut2_round);
	s1 = smooth_max(s1, -c3, cut3_round);
	s1 = max(s1, -c4);
	float s2 = g2_solid(p);
	s2 = smooth_max(s2, -c0, cut0_round);
	s2 = smooth_max(s2, -c1, cut1_round);
	s2 = smooth_max(s2, -c2, cut2_round);
	s2 = smooth_max(s2, -c3, cut3_round);
	s2 = max(s2, -c4);
	ds = min(min(s0, s1), s2);
	if (ds > near) {
		return ds;
	}
	float d = 1e9;
	float best = 1e9;
	vec4 t;
	if (s0 < d) {
		float e = g0_carved(p, s0, levels.x, t);
		if (e < best) {
			best = e; group = 0; group_ds = s0; trap = t;
		}
		d = min(d, e);
	}
	if (s1 < d) {
		float e = g1_carved(p, s1, levels.y, t);
		if (e < best) {
			best = e; group = 1; group_ds = s1; trap = t;
		}
		d = min(d, e);
	}
	if (s2 < d) {
		float e = g2_carved(p, s2, levels.z, t);
		if (e < best) {
			best = e; group = 2; group_ds = s2; trap = t;
		}
		d = min(d, e);
	}
	return d;
}

float carved_distance(vec3 p, LEVELS levels, float eps, out float ds, out vec4 trap) {
	int group;
	float group_ds;
	return joined(p, levels, max(4.0 * eps, 0.02), ds, group, group_ds, trap);
}

float carved(vec3 p, LEVELS levels) {
	float ds;
	int group;
	float group_ds;
	vec4 trap;
	return joined(p, levels, 1e9, ds, group, group_ds, trap);
}

float least_cell() {
	return min(min(g0_least_cell(), g1_least_cell()), g2_least_cell());
}

float whole_shell() {
	return max(max(g0_shell_depth, g1_shell_depth), g2_shell_depth);
}

LEVELS levels_for(float footprint) {
	return vec4(levels_shown(footprint, 2.0 * g0_least_cell(), g0_fold_scale, g0_iterations), levels_shown(footprint, 2.0 * g1_least_cell(), g1_fold_scale, g1_iterations), levels_shown(footprint, 2.0 * g2_least_cell(), g2_fold_scale, g2_iterations), 0.0);
}

LEVELS levels_at_most(float most) {
	return min(vec4(g0_iterations, g1_iterations, g2_iterations, 0.0), vec4(most));
}

float cell_exit(vec3 p, vec3 rd) {
	float far = 1e9;
	return far;
}

Look look_at(vec3 p, LEVELS levels, inout float ds, inout vec4 trap) {
	int group;
	float whole;
	joined(p, levels, 1e9, whole, group, ds, trap);
	if (group == 2) {
		return g2_look(levels.z);
	}
	if (group == 1) {
		return g1_look(levels.y);
	}
	return g0_look(levels.x);
}

#include "res://Experiments/RayMarch/raymarch_body.gdshaderinc"
