// The distance field of a tree, drawn as slices side by side, for bake_trees.gd. The first pass
// asks the tree's own formulas in each texel. They only know the wedge they are in, so the second
// one looks at the texels around for something nearer beyond its sides: no distance can be more
// than another texel's and the way there.
//
// The slices are of one height each, `columns` in a row, x to the right and z down.
render_mode unshaded, blend_disabled;

#include "res://Experiments/RayMarch/sdf_tree.gdshaderinc"

uniform int tree_seed = 1;
uniform int tree_number = 0;
uniform vec3 grid = vec3(100.0);
uniform float texel = 0.09;
uniform float columns = 10.0;
uniform bool second_pass = false;
uniform sampler2D first_pass : filter_nearest, repeat_disable;

void vertex() {
	now_seed = seed_of(tree_seed, uint(tree_number));
	now_wind = vec4(0.0);
	leaf_slant = vec2(tan(leaf_tilt), cos(leaf_tilt));
#ifdef TREE_FIR
	whorl_wedge = wedge(whorl_count);
#endif
}

ivec2 place_of(ivec3 at) {
	return ivec2(at.x + (at.y % int(columns)) * int(grid.x), at.z + (at.y / int(columns)) * int(grid.z));
}

void fragment() {
	ivec2 px = ivec2(FRAGCOORD.xy);
	ivec2 tile = px / ivec2(grid.xz);
	ivec3 at = ivec3(px.x % int(grid.x), tile.y * int(columns) + tile.x, px.y % int(grid.z));
	float d = 1.0;
	if (at.y < int(grid.y)) {
		if (!second_pass) {
			vec3 p = (vec3(at) + 0.5 - vec3(0.5, 0.0, 0.5) * grid) * texel;
			vec4 trap;
			vec4 bark;
			vec3 crack;
#ifdef TREE_BROAD
			d = tree_distance(p, Tree(vec3(0.0, 1.0, 0.0), levels_most, 1.0, 0.0, FAR), trap, bark, crack);
#else
			d = tree_distance(p, Tree(vec3(0.0, 1.0, 0.0), 1.0, 1.0, 0.0, FAR), trap, bark, crack);
#endif
		} else {
			const int R = 6;
			d = texelFetch(first_pass, place_of(at), 0).r;
			for (int y = -R; y <= R; y++) {
				for (int z = -R; z <= R; z++) {
					for (int x = -R; x <= R; x++) {
						ivec3 to = at + ivec3(x, y, z);
						if (all(greaterThanEqual(to, ivec3(0))) && all(lessThan(to, ivec3(grid)))) {
							d = min(d, texelFetch(first_pass, place_of(to), 0).r + length(vec3(float(x), float(y), float(z))) * texel);
						}
					}
				}
			}
			d = (d + 0.1) / 0.7;
		}
	}
	COLOR = vec4(second_pass ? clamp(d, 0.0, 1.0) : clamp(d, -1.0, 2.0), 0.0, 0.0, 1.0);
}
