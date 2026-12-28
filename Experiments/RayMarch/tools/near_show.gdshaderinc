// For the trial of an impostor right up close (near_test.gd): shows the pictures of near_capture.gdshaderinc from another place, on
// the back faces of the thing's box, so that the camera may be inside it. The pictures are followed along the ray, a texel at a
// time where `search_steps` allows, and then between the last two places.
//
// A ray that stays in front of all that the picture shows is known to be empty. One that goes behind something, or off the picture's
// edge, and meets nothing after that, has no answer there: with `fill` it is marched, from where it was lost to where the picture has it again.
#include "res://Experiments/RayMarch/tools/near_life.gdshaderinc"

uniform sampler2D shapes : filter_nearest, repeat_disable;
uniform sampler2D colors : filter_nearest, repeat_disable;
uniform int search_steps = 32;
// 0 marches nothing, 1 rays without an answer, 2 those too that met something only after they had been behind another.
uniform int fill = 0;
// A ray meets what a texel shows if it is as deep as that within so many texels of it.
uniform float thick = 1.5;
// Nothing in the picture is nearer to its camera than this.
uniform float near_least = 0.02;
// Red where a ray has no answer, green where it has one, blue where that is in doubt.
uniform bool show_answers = false;

varying vec3 v_pos;
varying vec3 v_ray;

void vertex() {
	v_pos = VERTEX;
	mat4 to_local = inverse(MODEL_MATRIX);
	vec3 eye = (to_local * vec4(MAIN_CAM_INV_VIEW_MATRIX[3].xyz, 1.0)).xyz;
	now_life = life_now(MAIN_CAM_INV_VIEW_MATRIX[3].xyz, MODEL_MATRIX[3].xyz, eye, 0.0);
#ifdef ARMS
	vec4 made[SPINE_ENDS] = make_spines(now_life);
	for (int i = 0; i < SPINE_ENDS; i++) {
		spine[i] = made[i];
	}
#endif
	v_ray = VERTEX - eye;
}

// One place on the ray, `s` of the way across the picture: the texel, and whether the ray is behind what that shows.
// Across the picture, 1 / depth goes evenly.
bool behind(vec2 a, vec2 b, vec2 depths, float s, out ivec2 texel, out float mine, out float its) {
	mine = 1.0 / mix(depths.x, depths.y, s);
	texel = ivec2(floor(mix(a, b, s)));
	its = texelFetch(shapes, texel, 0).b;
	return mine >= its;
}

void fragment() {
	if (grown <= 0.0) {
		discard;
	}
	vec3 rd = normalize(v_ray);
	vec3 eye = v_pos - v_ray;
	float pixel = 2.0 / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);
	vec2 span = box_span(eye, rd);
	if (span.x >= span.y) {
		discard;
	}
	vec2 size = vec2(textureSize(shapes, 0));
	vec3 o = (eye - near_eye) * near_axes;
	vec3 d = rd * near_axes;
	float t = -1.0;
	// From where it was first lost, to where the picture has it again for the last time.
	float lost = -1.0;
	float until = span.y;
	bool doubt = false;
	// What marching finds, where that is asked.
	bool marched = false;
	float eps = 0.0;
	vec4 trap = vec4(0.0);
	vec4 what = vec4(0.0);
	ivec2 found = ivec2(0);
	float its_depth = 0.0;

	float first = span.x;
	float last = span.y;
	// The part of it that is ahead of the picture's camera.
	if (d.z < -1e-6) {
		last = min(last, (near_least - o.z) / d.z);
	} else if (o.z + d.z * first < near_least) {
		first = d.z > 1e-6 ? (near_least - o.z) / d.z : last;
	}
	if (first < last) {
		vec3 qa = o + d * first;
		vec3 qb = o + d * last;
		vec2 a = (qa.xy / qa.z / near_wide * 0.5 + 0.5) * size;
		vec2 b = (qb.xy / qb.z / near_wide * 0.5 + 0.5) * size;
		vec2 depths = vec2(1.0 / qa.z, 1.0 / qb.z);
		// The part of it that the picture has.
		vec2 go = b - a;
		vec2 slow = mix(go, vec2(1e-5), lessThan(abs(go), vec2(1e-5)));
		vec2 one = (vec2(0.001) - a) / slow;
		vec2 two = (size - 0.001 - a) / slow;
		float from = max(max(min(one.x, two.x), min(one.y, two.y)), 0.0);
		float to = min(min(max(one.x, two.x), max(one.y, two.y)), 1.0);
		if (from >= to) {
			lost = span.x;
		} else {
			if (from > 0.0 && fill > 0) {
				// It begins beside the picture, close to the camera: that much of it is marched, and is nearly always empty.
				t = span.x;
				marched = near_march(eye, rd, pixel, (1.0 / mix(depths.x, depths.y, from) - o.z) / d.z, t, eps, trap, what);
				t = marched ? t : -1.0;
			}
			int steps = clamp(int(ceil(length(go) * (to - from))), 1, search_steps);
			int halvings = int(ceil(log2(max(length(go) * (to - from) / float(steps), 1.0)) + 1.0));
			float before = from;
			ivec2 texel;
			float mine;
			float its;
			bool was = false;
			for (int i = 0; i <= steps && !marched; i++) {
				float here = mix(from, to, float(i) / float(steps));
				bool now = behind(a, b, depths, here, texel, mine, its);
				if (now && !was && i > 0) {
					// Between the two, where it goes behind, to a texel.
					float low = before;
					float high = here;
					for (int k = 0; k < halvings; k++) {
						float middle = 0.5 * (low + high);
						if (behind(a, b, depths, middle, texel, mine, its)) {
							high = middle;
						} else {
							low = middle;
						}
					}
					behind(a, b, depths, high, texel, mine, its);
				}
				// Where along the picture the ray is as deep as what is there.
				float same = (1.0 / its - depths.x) / (depths.y - depths.x);
				if (now && distance(mix(a, b, same), vec2(texel) + 0.5) < thick) {
					t = (its - o.z) / d.z;
					found = texel;
					its_depth = its;
					doubt = lost >= 0.0;
					break;
				}
				if (now && lost < 0.0) {
					lost = (1.0 / mix(depths.x, depths.y, before) - o.z) / d.z;
				}
				if (now) {
					until = span.y;
				} else if (was) {
					until = (1.0 / mix(depths.x, depths.y, here) - o.z) / d.z;
				}
				was = now;
				before = here;
			}
			if (t < 0.0 && to < 1.0) {
				lost = lost >= 0.0 ? lost : (1.0 / mix(depths.x, depths.y, to) - o.z) / d.z;
				until = span.y;
			}
		}
	} else if (o.z + d.z * span.y >= near_least) {
		lost = span.x;
	}

	bool unknown = t < 0.0 && lost >= 0.0;
	vec3 n;
	vec3 color;
	float occ;
	float thin;
	float glow;
	float rough;
	if (fill > 0 && unknown || fill > 1 && doubt) {
		t = clamp(lost, span.x, span.y);
		marched = near_march(eye, rd, pixel, doubt ? span.y : until, t, eps, trap, what);
		if (!marched) {
			discard;
		}
	}
	if (marched) {
		float s = life_scale * max(grown, 1e-3);
		vec3 hit = eye + rd * t;
		float detail = pixel * now_life.w / s;
		float near = pixel * t / s;
		n = life_normal(hit, max(eps, detail_levels > 0.0 ? 2e-5 * s : 3e-4 * s), detail, near);
		occ = life_occlusion(hit, n, s, eps, detail);
		life_paint(trap, what, near, n, rd, color, thin, glow, rough);
	} else if (t >= 0.0) {
		// The four texels around it, but for those of another surface.
		vec3 q = o + d * t;
		vec2 at = (q.xy / q.z / near_wide * 0.5 + 0.5) * size - 0.5;
		vec2 low = floor(at);
		vec2 part = at - low;
		float wide = 6.0 * its_depth * near_wide.y * 2.0 / size.y;
		// If none of them is near, the one it met.
		float sum = 1e-4;
		vec4 shape = texelFetch(shapes, found, 0);
		vec4 paint_there = texelFetch(colors, found, 0);
		n = unfold_normal(shape.rg) * sum;
		color = paint_there.rgb * sum;
		vec2 light = unpack_two(paint_there.a) * sum;
		vec2 look = unpack_two(shape.a) * sum;
		float depth = its_depth * sum;
		for (int i = 0; i < 4; i++) {
			vec2 corner = vec2(float(i & 1), float(i >> 1));
			ivec2 texel = ivec2(low + corner);
			shape = texelFetch(shapes, texel, 0);
			vec2 share = mix(1.0 - part, part, corner);
			float weight = share.x * share.y;
			if (abs(shape.b - its_depth) > wide || any(lessThan(texel, ivec2(0))) || any(greaterThanEqual(texel, ivec2(size)))) {
				continue;
			}
			paint_there = texelFetch(colors, texel, 0);
			sum += weight;
			n += unfold_normal(shape.rg) * weight;
			color += paint_there.rgb * weight;
			light += unpack_two(paint_there.a) * weight;
			look += unpack_two(shape.a) * weight;
			depth += shape.b * weight;
		}
		n = normalize(n);
		color /= sum;
		occ = 1.0 - light.x / sum;
		thin = light.y / sum;
		glow = 2.0 * look.x / sum;
		rough = look.y / sum;
		// With the ray along the picture's plane, its depth would tell little of where that is.
		if (abs(d.z) > 0.05) {
			t = max((depth / sum - o.z) / d.z, 0.02);
		}
	} else if (!(show_answers && unknown)) {
		discard;
	}
	if (t < 0.0) {
		t = span.y;
	}
	vec3 surf_view = (VIEW_MATRIX * (MODEL_MATRIX * vec4(eye + rd * t, 1.0))).xyz;
	vec4 clip = PROJECTION_MATRIX * vec4(surf_view, 1.0);
	DEPTH = clip.z / clip.w;
	if (show_answers) {
		ALBEDO = vec3(0.0);
		SPECULAR = 0.0;
		EMISSION = unknown ? vec3(1.0, 0.0, 0.0) : doubt ? vec3(0.0, 0.0, 1.0) : vec3(0.0, 1.0, 0.0);
	} else {
		ALBEDO = color;
		NORMAL = normalize((VIEW_MATRIX * MODEL_MATRIX * vec4(n, 0.0)).xyz);
		ROUGHNESS = rough;
		SPECULAR = 0.4;
		BACKLIGHT = through_color * through_energy * thin;
		EMISSION = glow_color * glow_energy * glow;
		AO = 1.0 - ao_strength * occ;
		AO_LIGHT_AFFECT = ao_direct;
		LIGHT_VERTEX = surf_view;
	}
}
