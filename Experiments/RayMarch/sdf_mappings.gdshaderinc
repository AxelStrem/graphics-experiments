// How a point of the solid becomes a point of a fractal's cell: which mirrors the pattern
// is seen through. Included after sdf_solids.gdshaderinc, as MAPPING_SURFACE needs to know
// the solid. A prefab's shader (PREFAB) calls the functions of the mapping each of its
// groups has, and has no MAPPING_SURFACE.
//
// Wedges and polyhedral mirrors are made of reflections only, so like the grid they keep
// distances true. Polar and spherical coordinates would stretch space instead, more the
// farther from the radius they are measured at.

// A kaleidoscope round the y axis: x is outwards along the middle of the wedge, z across.
vec3 fold_wedges(vec3 p, float wedges) {
	float half_angle = PI / wedges;
	float a = abs(mod(atan(p.z, p.x) + half_angle, 2.0 * half_angle) - half_angle);
	return vec3(length(p.xz) * vec2(cos(a), sin(a)), p.y).xzy;
}

// A kaleidoscope round a point, with z outwards. Its mirrors are x = 0, y = 0 and the one
// with the normal `third`; RayMarchSolid has the normals, and how many times to fold.
vec3 fold_polyhedral(vec3 p, int times, vec3 third) {
	for (int i = 0; i < times; i++) {
		p.xy = abs(p.xy);
		p -= 2.0 * min(0.0, dot(p, third)) * third;
	}
	return p;
}

// Into one cell of [-1, 1]: a triangle wave, so that every other one is mirrored.
vec3 mirrored_cells(vec3 q) {
	return abs(mod(q + 1.0, 4.0) - 2.0) - 1.0;
}

vec3 repeated_cells(vec3 q) {
	return mod(q + 1.0, 2.0) - 1.0;
}

// How far a ray may go before it leaves its cell, from the point `q` in it. Only repeated
// cells need it: they do not meet at their faces, so a cell's distance says nothing of what
// is in the next one. Mirrored ones do.
float repeated_cell_exit(vec3 q, vec3 rd, vec3 half_size) {
	vec3 safe = mix(rd, vec3(1e-6), lessThan(abs(rd), vec3(1e-6)));
	vec3 t = (sign(safe) - q) * half_size / safe;
	return max(min(t.x, min(t.y, t.z)), 0.0) + 1e-3 * min(half_size.x, min(half_size.y, half_size.z));
}

#ifndef PREFAB
const int MAPPING_GRID = 0;
const int MAPPING_REPEAT = 1;
const int MAPPING_WEDGES = 2;
const int MAPPING_POLYHEDRAL = 3;
const int MAPPING_SURFACE = 4;

// One of the above, for the whole material. A wrapper that does not define MAPPED has the
// grid only: choosing at every step costs 8-15% of the solids' time, even for the grid.
#ifdef MAPPED
uniform int mapping = 0;
#else
const int mapping = MAPPING_GRID;
#endif
// Half a cell's size along each axis. RayMarchSolid sizes and shifts the cells so that the
// solid's surface lies on their faces: each face of a box is then a mirror plane, and the
// pattern reflects at the solid's boundary.
uniform vec3 cell = vec3(1.0);
// The solid's centre in cells: 0 is a cell's centre, 1 its face.
uniform vec3 cell_shift = vec3(0.0);
// Wedges round the y axis, each mirrored in its middle too.
uniform float sectors = 8.0;
// The polyhedral mirrors: how many times to fold (3 for the tetrahedron's, 4 for the
// octahedron's, 5 for the icosahedron's), and the third mirror's normal; the others are
// x = 0 and y = 0.
uniform int mirror_folds = 5;
uniform vec3 mirror_normal = vec3(-0.5, -0.809017, 0.309017);
// What to multiply the distance by where the mapping stretches space (MAPPING_SURFACE).
uniform float mapping_bound = 1.0;

// Two coordinates along the solid's surface and, as z, the distance to it. Only for the
// solids RayMarchSolid gives MAPPING_SURFACE.
vec3 surface_coords(vec3 p, float ds) {
#ifdef SOLID_BOX
	// The distances to the three faces nearest, the nearest last. Swapping two of them is
	// a mirror in the plane between two faces, so this is exact.
	vec3 e = abs(p) - solid.xyz;
	if (e.x > e.y) e.xy = e.yx;
	if (e.y > e.z) e.yz = e.zy;
	if (e.x > e.y) e.xy = e.yx;
	return e;
#elif defined(SOLID_SPHERE)
	return vec3(fold_polyhedral(p, mirror_folds, mirror_normal).xy, ds);
#elif defined(SOLID_CONE)
	// A straight cylinder: the wall and the cap swap as a box's faces do.
	vec2 e = vec2(length(p.xz) - solid.y, abs(p.y) - solid.x);
	return vec3(fold_wedges(p, sectors).z, min(e.x, e.y), max(e.x, e.y));
#elif defined(SOLID_CAPSULE)
	return vec3(fold_wedges(p, sectors).z, p.y, ds);
#else
	return p;
#endif
}

// The point in cells, before those are folded into one. `ds` is the solid's distance.
vec3 to_cells(vec3 p, float ds) {
#ifdef SOLID_MESH
	p -= field_middle;
#endif
	if (mapping == MAPPING_WEDGES) {
		p = fold_wedges(p, sectors);
	} else if (mapping == MAPPING_POLYHEDRAL) {
		p = fold_polyhedral(p, mirror_folds, mirror_normal);
	} else if (mapping == MAPPING_SURFACE) {
		p = surface_coords(p, ds);
	}
	return p / cell + cell_shift;
}

vec3 into_cell(vec3 q) {
	return mapping == MAPPING_REPEAT ? repeated_cells(q) : mirrored_cells(q);
}

float cell_exit(vec3 p, vec3 rd) {
	if (mapping != MAPPING_REPEAT) {
		return 1e9;
	}
#ifdef SOLID_MESH
	p -= field_middle;
#endif
	return repeated_cell_exit(into_cell(p / cell + cell_shift), rd, cell);
}
#endif
