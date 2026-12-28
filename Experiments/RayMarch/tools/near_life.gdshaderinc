// For the trial of an impostor right up close (near_test.gd): the march of raymarch_life.gdshaderinc with its wrap,
// as a function, for near_capture.gdshaderinc and near_show.gdshaderinc. After one LIFE_*.
#include "res://Experiments/RayMarch/sdf_life.gdshaderinc"
#include "res://Experiments/RayMarch/life_pose.gdshaderinc"
#include "res://Experiments/RayMarch/life_surface.gdshaderinc"
#include "res://Experiments/RayMarch/impostor_view.gdshaderinc"

uniform int max_steps = 64;
uniform float relaxation = 0.85;
uniform float hit_pixels = 0.5;
uniform float creep = 0.01;
uniform sampler2D wrap : filter_linear, repeat_disable;
uniform vec3 wrap_grid = vec3(32.0);
uniform float wrap_columns = 6.0;
uniform int wrap_reads = 48;
uniform bool use_wrap = true;

// The picture: from where, its axes (right, down, ahead) in the box's own units, and how wide half of it is at a distance of 1.
uniform vec3 near_eye;
uniform mat3 near_axes;
uniform vec2 near_wide;

// A camera nearer to the box than this is as one inside it, as raymarch_life.gdshaderinc has it.
const float INSIDE_FROM = 0.3;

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

// Where a ray is in the box: from and to.
vec2 box_span(vec3 eye, vec3 rd) {
	vec3 safe = mix(rd, vec3(1e-6), lessThan(abs(rd), vec3(1e-6)));
	vec3 to_front = (-sign(safe) * hull_half - eye) / safe;
	vec3 to_back = (sign(safe) * hull_half - eye) / safe;
	return vec2(max(max(to_front.x, max(to_front.y, to_front.z)), 0.02), min(to_back.x, min(to_back.y, to_back.z)));
}

// From `t` on to `last`, both from the eye; false if it meets nothing. `pixel` is a pixel's width at a distance of 1.
bool near_march(vec3 eye, vec3 rd, float pixel, float last, inout float t, out float eps, out vec4 trap, out vec4 at) {
	float s = life_scale * max(grown, 1e-3);
	float away = now_life.w;
	float detail = pixel * away / s;
	float least = detail_levels > 0.0 ? 2e-5 : 1e-4;
	int steps = max_steps;
#if defined(LIFE_CREATURE) || defined(LIFE_FERN)
	if (detail_levels > 0.0 && away <= INSIDE_FROM) {
		steps *= 2;
	}
#endif
	float little = 0.15 * 2.0 * hull_half.x / (wrap_grid.x - 1.0);
	if (use_wrap) {
		steps = int(float(steps) * mix(0.67, 1.0, 1.0 / (1.0 + away / hull_half.x)));
	}
	eps = max(pixel * t * hit_pixels, least * s);
	float d = 0.0;
	bool missed = false;
	for (int i = 0; i < steps; i++) {
		if (use_wrap) {
			for (int k = 0; k < wrap_reads && t <= last; k++) {
				float room = wrap_room(eye + rd * t);
				if (room < little) {
					break;
				}
				t += room;
			}
			if (t > last) {
				missed = true;
				break;
			}
			eps = max(pixel * t * hit_pixels, least * s);
		}
		d = carved(eye + rd * t, detail, pixel * t / s, trap, at);
		if (d < eps * (1.0 + creep * max(float(i) - 0.25 * float(steps), 0.0))) {
			break;
		}
		t += max(min(d * relaxation, trap.z), 0.5 * eps);
		if (t > last) {
			missed = true;
			break;
		}
		eps = max(pixel * t * hit_pixels, least * s);
	}
	return !missed && d <= 3.0 * eps * (1.0 + creep * 0.75 * float(steps));
}
