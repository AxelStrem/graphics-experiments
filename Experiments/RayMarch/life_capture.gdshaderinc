// Draws the picture of a living thing that stands for it far away, into a tile of an atlas
// (raymarch_impostors.gd), a ray for each texel. For a wrapper in shaders/ that defines one LIFE_*. It asks the
// same formulas as raymarch_life.gdshaderinc, in the pose of this moment.
//
// It is drawn twice, into two atlases, as each has room for four numbers only:
//   the shape    the normal in two numbers, how far behind the middle of the box it is, seen
//                from where the picture is taken, and how much it glows with how rough it is, or of fur
//                which way the hairs go;
//   the colours  with `coloring`: the colour, and how much light goes through it with what shades it. It
//                finds the place in the first and does not march again, but for fur, whose colour is
//                gathered all the way through the hairs.
// All are plain numbers, no light in them. The sun's picture, for the shadow, has the shape alone.
render_mode unshaded, blend_disabled;

#include "res://Experiments/RayMarch/sdf_life.gdshaderinc"
#include "res://Experiments/RayMarch/life_pose.gdshaderinc"
#include "res://Experiments/RayMarch/life_surface.gdshaderinc"
#include "res://Experiments/RayMarch/impostor_view.gdshaderinc"
#ifdef LIFE_FUR
#include "res://Experiments/RayMarch/fur_gather.gdshaderinc"
#endif

uniform bool coloring = false;
uniform sampler2D shapes : filter_nearest, repeat_disable;

// What this picture is told, in one uniform, as setting each costs the CPU: RayMarchImpostors._draw().
uniform vec4 told[5];
// Where the camera and the thing are in the world, and the camera in the box's own units: its pose goes by them.
#define seen_camera told[0].xyz
#define seen_place told[1].xyz
#define seen_eye told[2].xyz
// A pixel's width at a distance of 1, as raymarch_life.gdshaderinc has it.
#define seen_pixel told[0].w
// How large a texel is, on the plane through the box's middle.
#define picture_cell told[1].w
#define picture_of_sun (told[2].w > 0.5)
// Where the picture is taken from: the camera, or far away in the sun's direction.
#define picture_from told[3].xyz
// Its corner in the atlas, and its size.
#define picture_tile told[4]

uniform int max_steps = 64;
uniform float relaxation = 0.85;
uniform float hit_pixels = 0.5;
uniform float creep = 0.01;
uniform float shadow_pixel = 0.0011;

void vertex() {
	now_life = life_now(seen_camera, seen_place, seen_eye, TIME);
#ifdef ARMS
	vec4 made[SPINE_ENDS] = make_spines(now_life);
	for (int i = 0; i < SPINE_ENDS; i++) {
		spine[i] = made[i];
	}
#endif
}

// Along a ray from `t` on, until it meets something; false if it leaves the box, or ends in the open.
bool march(vec3 rd, float detail, float pixel, float narrow, float last, inout float t, out float eps, out vec4 trap, out vec4 at) {
	eps = max(pixel * t * hit_pixels, narrow);
	float d = 0.0;
	for (int i = 0; i < max_steps; i++) {
		d = carved(picture_from + rd * t, detail, picture_of_sun ? FAR : pixel * t / (life_scale * max(grown, 1e-3)), trap, at);
		if (d < eps * (1.0 + creep * max(float(i) - 0.25 * float(max_steps), 0.0))) {
			break;
		}
		t += max(min(d * relaxation, trap.z), 0.5 * eps);
		if (t > last) {
			return false;
		}
		eps = max(pixel * t * hit_pixels, narrow);
	}
#ifdef LIFE_FUR
	// fur_gather() goes on from anywhere.
	if (!picture_of_sun) {
		return true;
	}
#endif
	return d <= 3.0 * eps * (1.0 + creep * 0.75 * float(max_steps));
}

void fragment() {
	COLOR = vec4(0.0, 0.0, NOTHING, 0.0);
	mat3 view = view_of(picture_from);
	float off = length(picture_from);
	vec2 on_plane = (FRAGCOORD.xy - picture_tile.xy - 0.5 * picture_tile.zw) * picture_cell;
	vec3 way = view * vec3(on_plane, off);
	vec3 rd = normalize(way);
	float s = life_scale * max(grown, 1e-3);
	float detail = (picture_of_sun ? shadow_pixel : seen_pixel) * now_life.w / s;
	float least = detail_levels > 0.0 ? 2e-5 : 1e-4;

	vec3 safe = mix(rd, vec3(1e-6), lessThan(abs(rd), vec3(1e-6)));
	vec3 to_front = (-sign(safe) * hull_half - picture_from) / safe;
	vec3 to_back = (sign(safe) * hull_half - picture_from) / safe;
	float t = max(to_front.x, max(to_front.y, to_front.z));
	float last = min(to_back.x, min(to_back.y, to_back.z));
	// The sun's rays are parallel, and what one of them meets is as wide as a quarter of a texel.
	float pixel = picture_of_sun ? 0.0 : seen_pixel;
	float narrow = picture_of_sun ? 0.25 * picture_cell : least * s;
	vec4 trap = vec4(0.0);
	vec4 at = vec4(0.0);

#ifdef LIFE_FUR
	// Where the shape has nothing, there is no colour to look for.
	bool any = !coloring || texelFetch(shapes, ivec2(FRAGCOORD.xy), 0).b < 0.5 * NOTHING;
	float eps;
	if (coloring) {
		COLOR = vec4(0.0);
	}
	if (any && grown > 0.0 && t < last && march(rd, detail, pixel, narrow, last, t, eps, trap, at)) {
		if (picture_of_sun) {
			COLOR = vec4(0.0, 0.0, dot(picture_from + rd * t, view[2]), 0.0);
		} else {
			vec3 eye = (picture_from + vec3(0.0, hull_half.y, 0.0)) / s;
			Gathered got = fur_gather(eye, rd, t / s, last / s, pixel, 0.0, 0.5);
			if (got.cover >= 0.5) {
				fur_surface(got, eye + rd * got.t, eye);
				vec2 way_of_hair = fold_normal(got.eye ? got.normal : got.along) * 0.5 + 0.5;
				// In the place of the light that goes through, whether it is hair.
				COLOR = coloring ? vec4(got.color, pack_two(fur_open(got), got.eye ? 0.0 : 1.0))
						: vec4(fold_normal(got.normal), dot(picture_from + rd * got.t * s, view[2]), pack_two(way_of_hair.x, way_of_hair.y));
			}
		}
	}
#else
	if (coloring) {
		float behind = texelFetch(shapes, ivec2(FRAGCOORD.xy), 0).b;
		COLOR = vec4(0.0);
		if (behind < 0.5 * NOTHING) {
			vec3 hit = picture_from + way * (1.0 + behind / off);
			vec3 n = unfold_normal(texelFetch(shapes, ivec2(FRAGCOORD.xy), 0).rg);
			float near = pixel * distance(hit, picture_from) / s;
			carved(hit, detail, near, trap, at);
			vec3 color;
			float thin;
			float glow;
			float rough;
			life_paint(trap, at, near, n, rd, color, thin, glow, rough);
			COLOR = vec4(color, pack_two(1.0 - life_occlusion(hit, n, s, max(near * s * hit_pixels, narrow), detail), thin));
		}
	} else if (grown > 0.0 && t < last) {
		float eps;
		if (march(rd, detail, pixel, narrow, last, t, eps, trap, at)) {
			vec3 hit = picture_from + rd * t;
			float near = pixel * t / s;
			vec3 n = life_normal(hit, max(eps, detail_levels > 0.0 ? least * s : 3e-4 * s), detail, near);
			vec3 color;
			float thin;
			float glow;
			float rough;
			life_paint(trap, at, near, n, rd, color, thin, glow, rough);
			COLOR = vec4(fold_normal(n), dot(hit, view[2]), pack_two(0.5 * glow, rough));
		}
	}
#endif
}
