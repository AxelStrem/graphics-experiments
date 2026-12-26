// Fractal sets that are not folds of a cube: the Mandelbulb, a quaternion Julia set, a
// pseudo-Kleinian set, and a path, such as an attractor's, from a baked field. Included by
// sdf_folds.gdshaderinc for a wrapper that defines FOLD_BULB, FOLD_JULIA, FOLD_KLEINIAN or
// FOLD_PATH. Each takes a point of [-1, 1] and gives `trap` as the folds do, so it can be
// carved into the cells of a wall, or stand free in a hull (FREE). FOLD_PATH stands free only.
//
// All these distances are estimates, good to a factor: a preset takes shorter steps with them.

// How much of the set the cell shows: half the cell's width in the set's own units.
uniform float set_zoom = 1.25;

#ifdef FOLD_PATH
// xyz: the way to the nearest point of the path's middle line, w: how far that is. In units of
// the cell, whose centre is the path's. Between texels a distance is off by most just where the
// tube is, which would make beads of it; the way there is right, but means nothing between two
// strands, and is given near the path only. path_tube() puts the two together.
uniform sampler3D path_distance : filter_linear, repeat_disable;
// The place along the path: the cosine and the sine of an angle that goes round many times, as
// those can be blended between texels where the angle itself could not.
uniform sampler3D path_place : filter_linear, repeat_disable;
uniform vec3 path_from = vec3(-1.0);
uniform vec3 path_size = vec3(2.0);
uniform float path_texel = 0.02;
// The tube's radius, in the same units.
uniform float path_radius = 0.02;

// `least` is the thinnest the tube may be here: thinner than a pixel, it would flicker.
float path_tube(vec3 p, float least, out vec4 trap) {
	vec3 q = clamp(p, path_from, path_from + path_size);
	vec4 way = textureLod(path_distance, (q - path_from) / path_size, 0.0);
	// Blending makes the distance too large by 0.72 texels at most. Where it says more than
	// that over the way's length, two ways that point apart have cancelled out.
	float near = length(way.xyz);
	float d = mix(near, way.w, smoothstep(0.72, 0.9, (way.w - near) / path_texel)) + length(p - q);
	trap = vec4(1.0, 1.0, 0.0, 1.0);
	// Much thicker, the strands would reach where the field says nothing of the way.
	return d - min(max(path_radius, least), 1.1 * path_texel);
}

// The place along the path nearest to `p`, from 0 to 1, once for each round of the angle.
float place_on_path(vec3 p) {
	// On the middle line, where no other strand has a say.
	p += textureLod(path_distance, (p - path_from) / path_size, 0.0).xyz;
	vec2 at = textureLod(path_place, (p - path_from) / path_size, 0.0).rg * 2.0 - 1.0;
	return fract(atan(at.y, at.x) / TAU);
}
#else
// The estimate for a point that is `r` from the centre after its iterations, which stretched
// space `dr` times. The surface is where r is `edge`: far smoother than whether the point
// ever escapes, and with fewer iterations a rounder set that still holds the whole one.
float escape_distance(float r, float dr, float edge) {
	return 0.5 * log(max(r, 1e-6) / edge) * r / dr;
}

// The same for a point that is out for good with `more` iterations to go, each raising r to
// `power`: `edge` counts for less by then, and with all of it the distance would jump where
// one more iteration is needed, which shows as thin lines where the set melts into something.
float escaped_distance(float r, float dr, float edge, float power, int more) {
	return 0.5 * (log(r) - log(edge) * pow(power, -float(more))) * r / dr;
}
const float OUT_FOR_GOOD = 8.0;

// The Mandelbulb: turn the point's two angles round `offset.x` times, raise its distance to
// that power, and add the starting point back. offset.y and .z are added to the angles, which
// makes it writhe. Only a whole power joins up behind, at x < 0.
float fold_bulb(vec3 p, float levels, vec3 offset, mat3 rotation, float zoom, out vec4 trap) {
	const float edge = 1.25;
	trap = vec4(1.0, 1.0, 0.0, 1e6);
	p *= zoom;
	vec3 c = p;
	float r = length(p);
	float dr = 1.0;
	float d = escape_distance(r, dr, edge);
	float d_prev = d;
	int n = int(ceil(min(levels, float(MAX_LEVELS))));
	for (int i = 0; i < n; i++) {
		float theta = acos(clamp(p.y / max(r, 1e-6), -1.0, 1.0)) * offset.x + offset.y;
		float phi = atan(p.z, p.x) * offset.x + offset.z;
		float grown_to = pow(max(r, 1e-6), offset.x - 1.0);
		dr = dr * grown_to * offset.x + 1.0;
		p = rotation * (grown_to * r * vec3(sin(theta) * cos(phi), cos(theta), sin(theta) * sin(phi))) + c;
		r = length(p);
		note_trap(trap, p, r * r, i);
		d_prev = d;
		d = escape_distance(r, dr, edge);
		if (r > OUT_FOR_GOOD && i < n - 1) {
			d = escaped_distance(r, dr, edge, offset.x, n - 1 - i);
			d_prev = d;
			break;
		}
	}
	return mix(d_prev, d, clamp(levels - float(n - 1), 0.0, 1.0)) / zoom;
}

// A slice of a quaternion Julia set: square the point and add a constant. The set looks the
// same from all sides of its real axis, here y, but for the direction the constant has, so
// three numbers say all: offset.x along the real axis, .y in the slice, .z out of it. With
// .z at 0 the set is a solid of revolution.
float fold_julia(vec3 p, float levels, vec3 offset, mat3 rotation, float zoom, out vec4 trap) {
	const float edge = 1.6;
	trap = vec4(1.0, 1.0, 0.0, 1e6);
	p *= zoom;
	float w = 0.0;
	float r = length(p);
	float dr = 1.0;
	float d = escape_distance(r, dr, edge);
	float d_prev = d;
	int n = int(ceil(min(levels, float(MAX_LEVELS))));
	for (int i = 0; i < n; i++) {
		p = rotation * p;
		dr *= 2.0 * r;
		vec3 q = vec3(2.0 * p.y * p.x + offset.y, 2.0 * p.y * p.y - r * r + offset.x, 2.0 * p.y * p.z);
		w = 2.0 * p.y * w + offset.z;
		p = q;
		r = sqrt(dot(p, p) + w * w);
		note_trap(trap, p, r * r, i);
		d_prev = d;
		d = escape_distance(r, max(dr, 1e-6), edge);
		if (r > OUT_FOR_GOOD && i < n - 1) {
			d = escaped_distance(r, dr, edge, 2.0, n - 1 - i);
			d_prev = d;
			break;
		}
	}
	return mix(d_prev, d, clamp(levels - float(n - 1), 0.0, 1.0)) / zoom;
}

// The pseudo-Kleinian set: a box fold of `offset` and an inversion in a sphere, with nothing
// added back. What is left are thin sheets, grown like coral, that fill all of space.
float fold_kleinian(vec3 p, float levels, vec3 offset, mat3 rotation, float min_radius2, float zoom, out vec4 trap) {
	trap = vec4(1.0, 1.0, 0.0, 1e6);
	p *= zoom;
	float dr = 1.0;
	float d = 0.5 * abs(p.y);
	float d_prev = d;
	int n = int(ceil(min(levels, float(MAX_LEVELS))));
	for (int i = 0; i < n; i++) {
		p = rotation * p;
		p = 2.0 * clamp(p, -offset, offset) - p;
		float r2 = dot(p, p);
		float k = max(min_radius2 / r2, 1.0);
		p *= k;
		dr *= k;
		note_trap(trap, p, r2, i);
		d_prev = d;
		d = 0.5 * abs(p.y) / dr;
	}
	return (mix(d_prev, d, clamp(levels - float(n - 1), 0.0, 1.0)) - 0.002) / zoom;
}
#endif
