// The fractals: three families of iterated folds. A wrapper in shaders/ defines one FOLD_*
// before including this.
//
// fold_distance() takes a point of one cell, a cube of [-1, 1], and returns the signed
// distance to the fractal in it, negative inside. Every fold but the sphere fold is a
// reflection, continuous and never stretching, so after scaling by the running scale the
// distance is a true lower bound and the march cannot step over anything. The sphere fold
// stretches space, so FOLD_BOXSPHERE follows the derivative and its distance is an estimate.
//
// `levels` is how many iterations to run, and may be a fraction: the last level is blended
// in, so that detail fades with distance instead of popping. A blend of two such bounds is
// one too.
//
// `trap` is for the colours: how close the orbit came to x = 0, to y = 0, the iteration (from
// 1, 0 for none) at which it came closest to the centre, and that distance squared.

uniform float fold_scale = 3.0;
uniform vec3 fold_offset = vec3(1.0);
// The rotation run before each iteration's folds, made from the preset's Euler angles.
uniform mat3 fold_rotation = mat3(1.0);
// The sphere fold's inner radius, squared (FOLD_BOXSPHERE).
uniform float fold_min_radius2 = 0.25;

// Slow motion of the two above, off at speed 0. The names hold "speed" for Tools/capture,
// which stops what moves by that. In radians a second:
uniform float spin_speed = 0.0;
uniform vec3 spin_axis = vec3(0.0, 1.0, 0.0);
uniform float breathe_speed = 0.0;
// How far fold_offset swings to each side.
uniform vec3 breathe_amount = vec3(0.0);

// fold_rotation and fold_offset as they are in this frame, set once in vertex().
varying flat mat3 now_rotation;
varying flat vec3 now_offset;

const int MAX_LEVELS = 12;

mat3 turn(vec3 axis, float angle) {
	vec3 a = normalize(axis);
	float c = cos(angle);
	float s = sin(angle);
	vec3 t = a * (1.0 - c);
	return mat3(t.x * a + vec3(c, s * a.z, -s * a.y), t.y * a + vec3(-s * a.z, c, s * a.x),
			t.z * a + vec3(s * a.y, -s * a.x, c));
}

void note_trap(inout vec4 trap, vec3 p, float r2, int i) {
	trap.xy = min(trap.xy, abs(p.xy));
	if (r2 < trap.w) {
		trap.zw = vec2(float(i + 1), r2);
	}
}

float unit_box(vec3 p) {
	vec3 q = abs(p) - 1.0;
	return length(max(q, vec3(0.0))) + min(max(q.x, max(q.y, q.z)), 0.0);
}

#ifdef FOLD_MENGER
// The Menger sponge as folds: mirror into one octant, sort the axes, and mirror the
// smallest one so that the middle of each edge is kept and the middle of each face is not.
float fold_distance(vec3 p, float levels, out vec4 trap) {
	trap = vec4(1.0, 1.0, 0.0, 1e6);
	float s = 1.0;
	float d = unit_box(p);
	float d_prev = d;
	float t = 0.5 * now_offset.z * (fold_scale - 1.0) / fold_scale;
	int n = int(ceil(min(levels, float(MAX_LEVELS))));
	for (int i = 0; i < n; i++) {
		p = abs(now_rotation * p);
		if (p.x < p.y) p.xy = p.yx;
		if (p.x < p.z) p.xz = p.zx;
		if (p.y < p.z) p.yz = p.zy;
		p.z = abs(p.z - t) - t;
		p.z *= fold_scale;
		p.xy = p.xy * fold_scale - now_offset.xy * (fold_scale - 1.0);
		s *= fold_scale;
		note_trap(trap, p, dot(p, p), i);
		d_prev = d;
		// Never outside the coarser level, whatever the coefficients do.
		d = max(d, unit_box(p) / s);
	}
	return mix(d_prev, d, clamp(levels - float(n - 1), 0.0, 1.0));
}
#endif

#ifdef FOLD_KALEIDO
// A kaleidoscopic iterated function system: mirror in the diagonal planes, rotate, scale
// towards one corner. Without the rotation it is a Sierpinski-like lattice.
float fold_distance(vec3 p, float levels, out vec4 trap) {
	trap = vec4(1.0, 1.0, 0.0, 1e6);
	float s = 1.0;
	float d = unit_box(p);
	float d_prev = d;
	int n = int(ceil(min(levels, float(MAX_LEVELS))));
	for (int i = 0; i < n; i++) {
		p = abs(p);
		if (p.x < p.y) p.xy = p.yx;
		p = now_rotation * p;
		if (p.x + p.y < 0.0) p.xy = -p.yx;
		if (p.x + p.z < 0.0) p.xz = -p.zx;
		if (p.y + p.z < 0.0) p.yz = -p.zy;
		p = p * fold_scale - now_offset * (fold_scale - 1.0);
		s *= fold_scale;
		note_trap(trap, p, dot(p, p), i);
		d_prev = d;
		d = unit_box(p) / s;
	}
	return mix(d_prev, d, clamp(levels - float(n - 1), 0.0, 1.0));
}
#endif

#ifdef FOLD_BOXSPHERE
// The Mandelbox: a box fold, a sphere fold, scale, and the starting point added back.
// fold_offset.x is how much of the Mandelbox a cell shows: half the cell's width in it.
float fold_distance(vec3 p, float levels, out vec4 trap) {
	trap = vec4(1.0, 1.0, 0.0, 1e6);
	float zoom = now_offset.x;
	p *= zoom;
	vec3 c = p;
	float dr = 1.0;
	float a = abs(fold_scale);
	float edge = 1.0;
	float d = -1.0;
	float d_prev = d;
	int n = int(ceil(min(levels, float(MAX_LEVELS))));
	for (int i = 0; i < n; i++) {
		p = now_rotation * p;
		p = clamp(p, vec3(-1.0), vec3(1.0)) * 2.0 - p;
		float k = 1.0 / clamp(dot(p, p), fold_min_radius2, 1.0);
		p = p * k * fold_scale + c;
		dr = dr * k * a + 1.0;
		note_trap(trap, p * 0.5, dot(p, p) * 0.25, i);
		d_prev = d;
		d = (length(p) - abs(a - 1.0)) / dr - edge;
		edge /= a;
	}
	return mix(d_prev, d, clamp(levels - float(n - 1), 0.0, 1.0)) / zoom;
}
#endif
