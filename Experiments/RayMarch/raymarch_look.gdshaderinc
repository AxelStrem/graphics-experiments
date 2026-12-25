// How the marched surface is coloured, and what the shading needs to know of its fractal:
// one for a solid, one for each group of a prefab. raymarch_body.gdshaderinc says what the
// colours mean.
struct Look {
	vec3 color_surface;
	vec3 color_deep;
	vec3 color_trap_a;
	vec3 color_trap_b;
	float trap_strength;
	int color_mode;
	vec3 palette_mid;
	vec3 palette_swing;
	vec3 palette_rate;
	vec3 palette_phase;
	vec3 crease_color;
	float crease_energy;
	float metallic;
	float roughness;
	float shell_depth;
	// Half the shortest side of a cell.
	float least_cell;
	// How many levels are shown here.
	float levels;
};
