// Draws the granule of granule_head.gdshaderinc: a part of a head with all of its own parts, as rays from outside to its middle
// find it, one for each texel. A texel's place says the direction, up in the middle, on equal areas.
shader_type canvas_item;
render_mode unshaded, blend_disabled;

#define LIFE_HEAD
#include "res://Experiments/RayMarch/sdf_life.gdshaderinc"

// How many texels wide this one is: each of its mipmaps is drawn by itself, with the parts that a pixel as wide as its texels shows.
uniform float granule_size = 512.0;
// Draws the occlusion there instead, as life_occlusion() has it, of what is this far off, against the part's radius; and the seams.
uniform bool shading = false;
uniform float shade_reach = 0.6;
// How dark the seams between neighbouring parts are, and how wide, in texels: as marching has them, about as wide as a pixel
// however near one is. Too narrow for the picture's texels, they would be lost in it.
uniform float seam_dark : hint_range(0.0, 1.0) = 1.0;
uniform float seam_wide = 1.6;

void vertex() {
	now_life = vec4(1.0, 0.0, 0.0, 0.0);
}

// Parts of a few texels only would be noise: with these numbers they show from about as large on as in marching.
float inside(vec3 q, float fine, out float top) {
	return part_shape(q, 1.0, 1.0, 1.6 * fine, fine, top);
}

// How much of a seam is at `q`: where two parts are as near. Those of a few texels only have none.
float seam(vec3 q, float fine) {
	float size = 1.0;
	float dark = 0.0;
	for (int level = 0; level < 7; level++) {
		float rim;
		float core = part_ball_distance(q, rim);
		Part part;
		Part beside;
		vec2 far;
		nearest_parts(q, part, beside, far);
		float wide = 2.0 * part.place.w * size / fine;
		if (wide < 8.0) {
			break;
		}
		// Not where the ball between them is seen.
		float touch = smoothstep(0.0, 0.15 * part.place.w, core) * (1.0 - smoothstep(0.0, 0.1 * part.place.w, far.x));
		dark = max(dark, (1.0 - smoothstep(0.3 * seam_wide, seam_wide, 0.5 * (far.y - far.x) * size / fine)) * smoothstep(8.0, 24.0, wide) * touch);
		q = into_part(q, part);
		size *= part.place.w;
	}
	return dark * seam_dark;
}

void fragment() {
	float low = picture_low();
	vec2 e = UV * 2.0 - 1.0;
	float up = max(1.0 - dot(e, e) * (1.0 - low), -0.98);
	vec3 u = vec3(normalize(e + 1e-7) * sqrt(max(1.0 - up * up, 0.0)), up).xzy;
	float fine = 2.0 * sqrt(2.0 * (1.0 - low)) / granule_size;
	float top;
	float high = 1.0;
	for (int i = 0; i < 400; i++) {
		float d = inside(u * high, fine, top);
		if (d < 2e-5) {
			break;
		}
		high -= d * 0.5;
	}
	vec3 hit = u * high;
	float unused;
	float h = max(0.5 * fine, 2e-4);
	// In loops, as each place where the formula stands makes the shader longer to compile.
	vec3 n = vec3(1e-12);
	for (int i = 0; i < 4; i++) {
		vec3 way = vec3(ivec3(i & 1, i >> 1, (i ^ (i >> 1)) & 1)) * 2.0 - 1.0;
		n += way * inside(hit + way * h, fine, unused);
	}
	n = normalize(n);
	if (shading) {
		float occ = 0.0;
		float w = 1.0;
		for (int i = 1; i <= 3; i++) {
			float far = shade_reach * float(i * i) / 9.0 + fine;
			occ += w * max(far - inside(hit + n * far, fine, unused), 0.0) / far;
			w *= 0.75;
		}
		COLOR = vec4(clamp(occ / 2.31, 0.0, 1.0), seam(hit, fine), 0.0, 1.0);
	} else {
		float over = 1.0 / (1.0 + u.y);
		COLOR = vec4(high - 1.0, dot(n, vec3(1.0 - u.x * u.x * over, -u.x, -u.x * u.z * over)), dot(n, vec3(-u.x * u.z * over, -u.z, 1.0 - u.z * u.z * over)), top);
	}
}
