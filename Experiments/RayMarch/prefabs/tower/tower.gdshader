// tower, written by tools/gen_prefabs.gd from its RayMarchPrefab.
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
uniform vec4 g0_s0_size;
uniform vec3 g0_s0_at;
uniform vec4 g0_s1_size;
uniform vec3 g0_s1_at;
uniform float g0_s1_round;
uniform vec4 g0_s2_size;
uniform vec3 g0_s2_at;
uniform float g0_s2_round;
uniform vec4 g0_s3_size;
uniform vec3 g0_s3_at;
uniform vec4 g0_s4_size;
uniform vec3 g0_s4_at;
uniform vec4 g0_s5_size;
uniform vec3 g0_s5_at;
uniform mat3 g0_s5_turn;
uniform vec4 g0_s6_size;
uniform vec3 g0_s6_at;
uniform mat3 g0_s6_turn;
uniform vec4 g0_s7_size;
uniform vec3 g0_s7_at;
uniform mat3 g0_s7_turn;
uniform vec4 g0_s8_size;
uniform vec3 g0_s8_at;
uniform mat3 g0_s8_turn;
uniform vec4 g0_s9_size;
uniform vec3 g0_s9_at;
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

float g0_solid(vec3 p) {
	float d = sd_cone(p - g0_s0_at, g0_s0_size);
	d = smooth_min(d, sd_cone(p - g0_s1_at, g0_s1_size), g0_s1_round);
	d = smooth_min(d, sd_cone(p - g0_s2_at, g0_s2_size), g0_s2_round);
	d = max(d, -sd_cone(p - g0_s3_at, g0_s3_size));
	d = max(d, -sd_box(p - g0_s4_at, g0_s4_size));
	d = max(d, -sd_box(g0_s5_turn * (p - g0_s5_at), g0_s5_size));
	d = max(d, -sd_box(g0_s6_turn * (p - g0_s6_at), g0_s6_size));
	d = max(d, -sd_box(g0_s7_turn * (p - g0_s7_at), g0_s7_size));
	d = max(d, -sd_box(g0_s8_turn * (p - g0_s8_at), g0_s8_size));
	d = max(d, -sd_box(p - g0_s9_at, g0_s9_size));
	return d;
}

float g0_least_cell() {
	return min(g0_cell.x, min(g0_cell.y, g0_cell.z));
}

vec3 g0_in_cell(vec3 p) {
	vec3 q = p - g0_s0_at;
	return mirrored_cells(q / g0_cell + g0_cell_shift);
}

float g0_carved(vec3 p, float ds, float levels, out vec4 trap) {
	float df = fold_kaleido(g0_in_cell(p), levels, g0_fold_scale, g0_fold_offset, g0_fold_rotation, trap) * g0_least_cell();
	return max(ds, min(df, ds + g0_shell_depth));
}

Look g0_look(float levels) {
	return Look(g0_color_surface, g0_color_deep, g0_color_trap_a, g0_color_trap_b, g0_trap_strength, g0_color_mode, g0_palette_mid, g0_palette_swing, g0_palette_rate, g0_palette_phase, g0_crease_color, g0_crease_energy, g0_metallic, g0_roughness, g0_shell_depth,
			g0_least_cell(), levels);
}

float g1_solid(vec3 p) {
	float d = sd_sphere(p - g1_s0_at, g1_s0_size);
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
// The carved groups put together, and which of them is nearest. Farther than `near` from
// the solids it is their uncarved distance.
float joined(vec3 p, LEVELS levels, float near, out float ds, out int group, out float group_ds, out vec4 trap) {
	group = 0;
	group_ds = 0.0;
	trap = vec4(1.0);
	float s0 = g0_solid(p);
	float s1 = g1_solid(p);
	ds = min(s0, s1);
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
	return min(g0_least_cell(), g1_least_cell());
}

float whole_shell() {
	return max(g0_shell_depth, g1_shell_depth);
}

LEVELS levels_for(float footprint) {
	return vec4(levels_shown(footprint, 2.0 * g0_least_cell(), g0_fold_scale, g0_iterations), levels_shown(footprint, 2.0 * g1_least_cell(), g1_fold_scale, g1_iterations), 0.0, 0.0);
}

LEVELS levels_at_most(float most) {
	return min(vec4(g0_iterations, g1_iterations, 0.0, 0.0), vec4(most));
}

float cell_exit(vec3 p, vec3 rd) {
	float far = 1e9;
	return far;
}

Look look_at(vec3 p, LEVELS levels, inout float ds, inout vec4 trap) {
	int group;
	float whole;
	joined(p, levels, 1e9, whole, group, ds, trap);
	if (group == 1) {
		return g1_look(levels.y);
	}
	return g0_look(levels.x);
}

#include "res://Experiments/RayMarch/raymarch_body.gdshaderinc"
