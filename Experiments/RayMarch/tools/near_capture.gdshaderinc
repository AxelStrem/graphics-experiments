// For the trial of an impostor right up close (near_test.gd): draws what the camera sees of one living thing into two
// pictures as large as the screen, as life_capture.gdshaderinc does for far ones, but with the camera's own axes and
// lens, and with the wrap. `b` of the first is how far ahead of the camera it is, not how far behind the box's middle.
render_mode unshaded, blend_disabled;

#include "res://Experiments/RayMarch/tools/near_life.gdshaderinc"

uniform bool coloring = false;
uniform sampler2D shapes : filter_nearest, repeat_disable;
// The camera and the thing in the world, for its pose, and a pixel's width.
uniform vec3 seen_camera;
uniform vec3 seen_place;
uniform float seen_pixel;

void vertex() {
	now_life = life_now(seen_camera, seen_place, near_eye, 0.0);
#ifdef ARMS
	vec4 made[SPINE_ENDS] = make_spines(now_life);
	for (int i = 0; i < SPINE_ENDS; i++) {
		spine[i] = made[i];
	}
#endif
}

void fragment() {
	vec2 on_plane = (UV * 2.0 - 1.0) * near_wide;
	vec3 way = near_axes * vec3(on_plane, 1.0);
	vec3 rd = normalize(way);
	float s = life_scale * max(grown, 1e-3);
	float detail = seen_pixel * now_life.w / s;
	float least = detail_levels > 0.0 ? 2e-5 : 1e-4;
	vec4 trap = vec4(0.0);
	vec4 at = vec4(0.0);
	vec3 color;
	float thin;
	float glow;
	float rough;
	if (coloring) {
		vec4 shape = texelFetch(shapes, ivec2(FRAGCOORD.xy), 0);
		COLOR = vec4(0.0);
		if (shape.b < 0.5 * NOTHING) {
			vec3 hit = near_eye + way * shape.b;
			vec3 n = unfold_normal(shape.rg);
			float near = seen_pixel * length(way) * shape.b / s;
			carved(hit, detail, near, trap, at);
			life_paint(trap, at, near, n, rd, color, thin, glow, rough);
			COLOR = vec4(color, pack_two(1.0 - life_occlusion(hit, n, s, max(near * s * hit_pixels, least * s), detail), thin));
		}
	} else {
		COLOR = vec4(0.0, 0.0, NOTHING, 0.0);
		vec2 span = box_span(near_eye, rd);
		float t = span.x;
		float eps;
		if (span.x < span.y && near_march(near_eye, rd, seen_pixel, span.y, t, eps, trap, at)) {
			vec3 hit = near_eye + rd * t;
			float near = seen_pixel * t / s;
			vec3 n = life_normal(hit, max(eps, detail_levels > 0.0 ? least * s : 3e-4 * s), detail, near);
			life_paint(trap, at, near, n, rd, color, thin, glow, rough);
			COLOR = vec4(fold_normal(n), t / length(way), pack_two(0.5 * glow, rough));
		}
	}
}
