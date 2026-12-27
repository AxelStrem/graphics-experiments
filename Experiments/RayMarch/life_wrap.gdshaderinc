// The wrap of a living thing: a grid over its box that says, for each point, how far a ray may go
// from there without meeting it. raymarch_wrap.gd draws it anew each frame, in the pose of that
// frame, as slices side by side, and raymarch_life.gdshaderinc (with WRAP) crosses the empty part of the box
// on it, instead of asking the thing's own costly distance. For a wrapper in shaders/ that defines one LIFE_*.
//
// How fine it is changes with the thing's size in the picture, in a texture of one size: a coarser one
// leaves the rest of it empty. The slices are of one height each, `wrap_columns` in a row, x to the right and z down. The
// outermost points lie on the box's sides, so that reading between points never leaves a slice.
// The texture's last row says for which pose they are.
render_mode unshaded, blend_disabled;

#include "res://Experiments/RayMarch/sdf_life.gdshaderinc"
#include "res://Experiments/RayMarch/life_pose.gdshaderinc"

// How many points, and slices in a row.
uniform vec3 wrap_grid = vec3(32.0);
uniform float wrap_columns = 6.0;
// The row that says for which pose it is.
uniform int wrap_last = 0;
// A pixel's width at a distance of 1, as raymarch_life.gdshaderinc has it.
uniform float wrap_pixel = 0.001;
// Where the camera and the thing are in the world, and the camera in the box's own units.
uniform vec3 wrap_camera = vec3(0.0);
uniform vec3 wrap_place = vec3(0.0);
uniform vec3 wrap_eye = vec3(0.0);
uniform float relaxation = 0.85;

void vertex() {
	// Nothing where a coarser grid leaves the texture empty. The other rect is the last row.
	if (UV.y > 0.5 && VERTEX.y < float(wrap_last) + 0.5) {
		VERTEX.y = ceil(wrap_grid.y / wrap_columns) * wrap_grid.z;
	}
	VERTEX.x = min(VERTEX.x, wrap_columns * wrap_grid.x);
	now_life = life_now(wrap_camera, wrap_place, wrap_eye, TIME);
#ifdef ARMS
	vec4 made[SPINE_ENDS] = make_spines(now_life);
	for (int i = 0; i < SPINE_ENDS; i++) {
		spine[i] = made[i];
	}
#endif
}

void fragment() {
	ivec2 px = ivec2(FRAGCOORD.xy);
	ivec3 grid = ivec3(wrap_grid);
	ivec2 tile = px / grid.xz;
	ivec3 at = ivec3(px.x % grid.x, tile.y * int(wrap_columns) + tile.x, px.y % grid.z);
	COLOR = vec4(0.0, 0.0, 0.0, 1.0);
	if (px.y == wrap_last) {
		// Of three numbers each, as a viewport keeps no alpha. Half floats hold a phase in
		// two parts well enough. The 1 is there once anything has been drawn.
		float phase = mod(now_life.y, 1024.0);
		COLOR.rgb = px.x == 0 ? vec3(now_life.x, floor(phase), fract(phase)) : px.x == 1 ? wrap_eye : vec3(wrap_pixel, 1.0, 0.0);
	} else if (at.y < grid.y && tile.x < int(wrap_columns)) {
		float s = life_scale * max(grown, 1e-3);
		vec3 p = (vec3(at) / (wrap_grid - 1.0) * 2.0 - 1.0) * hull_half;
		vec3 cell = 2.0 * hull_half / (wrap_grid - 1.0);
		// The finest detail that a place near this point can have.
		float near = wrap_pixel * max(distance(p, wrap_eye) - length(cell), 0.0) / s;
		vec4 trap;
		vec4 what;
		float d = life_distance((p + vec3(0.0, hull_half.y, 0.0)) / s, wrap_pixel * now_life.w / s, near, trap, what);
		// As long a step as the march would take from here, in whichever direction.
		COLOR.r = max(min(d * relaxation, trap.z), 0.0) * s;
	}
}
