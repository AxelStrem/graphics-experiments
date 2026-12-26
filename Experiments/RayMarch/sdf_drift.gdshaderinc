// What makes a fractal differ from place to place and change as the camera moves: the drift,
// one number for each ray, that pushes the pattern away from its preset. For a wrapper that
// defines DRIFT.
//
// It is worked out once, where the ray enters the hull, and stays the same all along the ray.
// So for that ray every fold is still a reflection, the pattern's own turn and shift are
// rigid, and the distance is as true a bound as without a drift. Were it to change from
// point to point of a ray, the ray could step through things. Neighbouring rays have nearly
// the same drift, so what is seen bends smoothly from one to the next.

// How fast the drift grows with the distance from the main camera, a metre, and how far from
// it that begins.
uniform float drift_distance = 0.0;
uniform float drift_near = 2.0;
// A smooth noise over the surface, this many metres wide, moving by its speed.
uniform float drift_noise = 0.0;
uniform float drift_noise_size = 4.0;
uniform float drift_noise_speed = 0.0;
// How much two solids differ, by a number from 0 to 1 made of where they stand. A solid that
// moves needs a number of its own instead, or it would change all the way: drift_own_seed.
uniform float drift_seed = 0.0;
uniform float drift_own_seed = -1.0;
uniform float drift_speed = 0.0;
// If above 0, the shape swings between this drift and its opposite, instead of going on
// without end. The colours and the light always go on.
uniform float drift_limit = 0.0;

// What a drift of 1 does. Turns the folds' rotation, in radians:
uniform float drift_rotation = 0.0;
uniform vec3 drift_axis = vec3(0.0, 1.0, 0.0);
// swings fold_offset, this far at most:
uniform vec3 drift_offset = vec3(0.0);
// screws the whole pattern round the solid's y axis, in radians for each metre of height:
uniform float drift_twist = 0.0;
// bends it into waves this high, and this long, in metres:
uniform float drift_bend = 0.0;
uniform float drift_bend_size = 6.0;
// moves on in the palette (1 is once round):
uniform float drift_phase = 0.0;
// and sends waves of light through the creases, this many. drift_glow is how dark it gets
// between them, and glow_palette how much of the light's colour comes from the palette.
uniform float drift_glow_rate = 0.0;
uniform float drift_glow : hint_range(0.0, 1.0) = 0.0;
uniform float glow_palette : hint_range(0.0, 1.0) = 0.0;
// The solid's farthest point from its y axis: a twist moves that the most.
uniform float drift_radius = 1.0;

// Cells that differ from each other, for the grids only (MAPPING_GRID, MAPPING_REPEAT): how
// far their folds do, and the parts of them that are left whole and taken out.
uniform float cell_variety = 0.0;
uniform float cells_whole : hint_range(0.0, 1.0) = 0.0;
uniform float cells_missing : hint_range(0.0, 1.0) = 0.0;

// The main camera in local space, also in the shadow pass; and the solid's seed and scale.
varying flat vec3 v_camera;
varying flat vec2 v_seed_scale;

struct Drifted {
	// How many levels to run, as fold_* take it.
	float levels;
	// The folds' coefficients. Of a grid with cell_variety some cells take the second turn.
	mat3 rotation;
	mat3 rotation_b;
	vec3 offset;
	// The pattern's own place: a turn round y, as its cosine and sine, then a shift.
	vec2 turned;
	vec3 shift;
	float drift;
};

vec3 hash3(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.xxy + p.yxx) * p.zyx);
}

// From -1 to 1.
float smooth_noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = p - i;
	f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	vec2 k = vec2(0.0, 1.0);
	return 2.0 * mix(mix(mix(hash3(i).x, hash3(i + k.yxx).x, f.x), mix(hash3(i + k.xyx).x, hash3(i + k.yyx).x, f.x), f.y),
			mix(mix(hash3(i + k.xxy).x, hash3(i + k.yxy).x, f.x), mix(hash3(i + k.xyy).x, hash3(i + k.yyy).x, f.x), f.y), f.z) - 1.0;
}

// The drift of the ray that enters the hull at `from`, and all it moves.
Drifted drift_at(vec3 from, float levels, float time) {
	float scale = v_seed_scale.y;
	float away = max(distance(from, v_camera) * scale - drift_near, 0.0);
	// Starts without a kink.
	away *= away / (away + 2.0);
	float drift = drift_distance * away + drift_seed * v_seed_scale.x + drift_speed * time;
	if (drift_noise != 0.0) {
		drift += drift_noise * smooth_noise(from * scale / drift_noise_size + 61.0 * v_seed_scale.x + drift_noise_speed * time * vec3(0.3, 1.0, 0.2));
	}
	float swing = drift_limit > 0.0 ? drift_limit * sin(drift / drift_limit) : drift;

	Drifted to;
	to.levels = levels;
	to.drift = drift;
	to.rotation = turn(drift_axis, drift_rotation * swing) * now_rotation;
	to.rotation_b = cell_variety > 0.0 ? turn(drift_axis.yzx + 0.1, 0.6 * cell_variety) * to.rotation : to.rotation;
	to.offset = now_offset + drift_offset * sin(swing);
#ifdef SOLID_MESH
	from -= field_middle;
#endif
	// Where a twist or a bend slants the pattern by much more than this, it smears.
	const float slant = 0.5;
	float screw = clamp(drift_twist * swing, -slant / drift_radius, slant / drift_radius) * from.y;
	to.turned = vec2(cos(screw), sin(screw));
	float waves = TAU / drift_bend_size;
	float high = clamp(drift_bend * swing, -slant / waves, slant / waves);
	to.shift = high * vec3(sin(waves * from.y + swing), 0.6 * sin(waves * (from.x + from.z) + 0.7 * swing), cos(waves * from.y + 0.8 * swing));
	return to;
}

vec3 turned_by(vec3 v, vec2 by) {
	return vec3(by.x * v.x - by.y * v.z, v.y, by.y * v.x + by.x * v.z);
}

// A point of the solid in the pattern's own place.
vec3 moved(vec3 p, Drifted by) {
#ifdef SOLID_MESH
	return turned_by(p - field_middle, by.turned) + field_middle + by.shift;
#else
	return turned_by(p, by.turned) + by.shift;
#endif
}

// Cells that differ are made this much larger than fits the solid, or its face would lie
// exactly between two of them and show specks of both.
const float LARGER = 1.002;

bool cells_differ() {
	return mapping <= MAPPING_REPEAT && cell_variety + cells_whole + cells_missing > 0.0;
}

float drifted_folds(vec3 q, float levels, vec3 offset, mat3 rotation, out vec4 trap) {
#ifdef FOLD_MENGER
	return fold_menger(q, levels, fold_scale, offset, rotation, trap);
#elif defined(FOLD_KALEIDO)
	return fold_kaleido(q, levels, fold_scale, offset, rotation, trap);
#elif defined(FOLD_BULB)
	return fold_bulb(q, levels, offset, rotation, set_zoom, trap);
#elif defined(FOLD_JULIA)
	return fold_julia(q, levels, offset, rotation, set_zoom, trap);
#elif defined(FOLD_KLEINIAN)
	return fold_kleinian(q, levels, offset, rotation, fold_min_radius2, set_zoom, trap);
#else
	return fold_boxsphere(q, levels, fold_scale, offset, rotation, fold_min_radius2, trap);
#endif
}

// The distance to the fractal at `p`, in cells.
float drifted_distance(vec3 p, Drifted by, float ds, out vec4 trap) {
	vec3 q = to_cells(moved(p, by), ds);
	if (!cells_differ()) {
		return drifted_folds(into_cell(q), by.levels, by.offset, by.rotation, trap);
	}
	q = (q - cell_shift) / LARGER + cell_shift;
	vec3 own = hash3(floor((q + 1.0) * 0.5) + 17.0 * v_seed_scale.x + 101.0);
	if (own.z < cells_whole + cells_missing) {
		trap = vec4(1.0, 1.0, 0.0, 1.0);
		return own.z < cells_whole ? unit_box(into_cell(q)) : 1.0;
	}
	return drifted_folds(into_cell(q), by.levels, by.offset + cell_variety * 0.4 * (own - 0.5), own.x < 0.5 ? by.rotation : by.rotation_b, trap);
}

// As cell_exit(). Cells that differ do not meet at their faces either.
float drifted_exit(vec3 p, vec3 rd, Drifted by) {
	if (mapping != MAPPING_REPEAT && !cells_differ()) {
		return 1e9;
	}
	p = moved(p, by);
#ifdef SOLID_MESH
	p -= field_middle;
#endif
	vec3 size = cells_differ() ? cell * LARGER : cell;
	return repeated_cell_exit(repeated_cells(p / size + cell_shift), turned_by(rd, by.turned), size);
}
