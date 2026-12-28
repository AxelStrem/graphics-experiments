// Written by tools/gen_shaders.py; see raymarch_life.gdshaderinc.
shader_type spatial;
render_mode depth_prepass_disabled, cull_front, shadows_disabled;

#define LIFE_CREATURE
#define WRAP
#define FIRST_PASS
#define INSIDE
#include "res://Experiments/RayMarch/raymarch_life.gdshaderinc"
