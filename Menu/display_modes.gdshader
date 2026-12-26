// The two display modes the engine has none for, drawn over the whole view by a quad on the
// walker's camera (display_modes.gd) from the depth buffer. That buffer has everything that
// writes depth, the ray marched surfaces and the impostors too, which the engine's own
// normal buffer leaves out: their shaders skip the depth prepass, where it is written.
shader_type spatial;
render_mode unshaded, fog_disabled, shadows_disabled, cull_disabled, depth_test_disabled, depth_draw_never;

uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
// False: depth. True: normals.
uniform bool normals = false;
// The distances, in metres, drawn white and black. Between them the grey is logarithmic,
// so that a leaf at arm's length and the horizon can both be read.
uniform float white_at = 0.05;
uniform float black_at = 1000.0;

void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 1.0, 1.0);
}

float depth_at(ivec2 pixel, ivec2 size) {
	return texelFetch(depth_texture, clamp(pixel, ivec2(0), size - 1), 0).r;
}

// The place in view space. The sky, at 0 as Z is reversed, comes out very far away.
vec3 place_at(ivec2 pixel, ivec2 size, mat4 inv_projection) {
	vec2 uv = (vec2(pixel) + 0.5) / vec2(size);
	vec4 p = inv_projection * vec4(uv * 2.0 - 1.0, max(depth_at(pixel, size), 1e-9), 1.0);
	return p.xyz / p.w;
}

// The step along one axis to whichever neighbour is nearer in depth, so that an edge does
// not mix the two surfaces it parts.
vec3 step_along(ivec2 pixel, ivec2 axis, vec3 here, ivec2 size, mat4 inv_projection) {
	vec3 ahead = place_at(pixel + axis, size, inv_projection) - here;
	vec3 behind = here - place_at(pixel - axis, size, inv_projection);
	// Past the edge of the screen there is no neighbour.
	if (any(greaterThanEqual(pixel + axis, size))) {
		return behind;
	}
	if (any(lessThan(pixel - axis, ivec2(0)))) {
		return ahead;
	}
	return abs(ahead.z) < abs(behind.z) ? ahead : behind;
}

vec3 srgb_to_linear(vec3 c) {
	return mix(pow((c + 0.055) / 1.055, vec3(2.4)), c / 12.92, lessThan(c, vec3(0.04045)));
}

void fragment() {
	ivec2 size = textureSize(depth_texture, 0);
	ivec2 pixel = ivec2(SCREEN_UV * vec2(size));
	vec3 shown = vec3(0.0);
	if (depth_at(pixel, size) > 0.0) {
		vec3 here = place_at(pixel, size, INV_PROJECTION_MATRIX);
		if (normals) {
			vec3 across = step_along(pixel, ivec2(1, 0), here, size, INV_PROJECTION_MATRIX);
			vec3 down = step_along(pixel, ivec2(0, 1), here, size, INV_PROJECTION_MATRIX);
			vec3 n = normalize(cross(across, down));
			// Towards the eye, whichever way the rows of pixels run.
			n *= dot(n, here) > 0.0 ? -1.0 : 1.0;
			shown = n * 0.5 + 0.5;
		} else {
			shown = vec3(1.0 - clamp(log(-here.z / white_at) / log(black_at / white_at), 0.0, 1.0));
		}
	}
	// The numbers above are what the screen is to show.
	ALBEDO = srgb_to_linear(shown);
}
